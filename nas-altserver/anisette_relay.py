"""Loopback-only Anisette v3 transport for slow upstream WebSocket handshakes."""
import asyncio
import logging
from contextlib import suppress

from aiohttp import ClientError, ClientSession, ClientTimeout, WSServerHandshakeError, WSMsgType, web

SERVER = "https://new.ani.sidestore.io"
SESSION = web.AppKey("session", ClientSession)
LOG = logging.getLogger("anisette-relay")


async def client(app):
    async with ClientSession(timeout=ClientTimeout(total=45, connect=18)) as session:
        app[SESSION] = session
        yield


async def http(request):
    body = await request.read()
    try:
        async with request.app[SESSION].request(
            request.method, SERVER + request.path, data=body or None,
            headers={"Content-Type": "application/json"}, allow_redirects=False
        ) as response:
            return web.Response(status=response.status, body=await response.read(),
                                content_type="application/json")
    except (ClientError, TimeoutError) as exc:
        LOG.warning("HTTP upstream failed: %s", type(exc).__name__)
        raise web.HTTPBadGateway() from None


async def open_upstream(session):
    # Retry only before the first application message. Never replay provisioning data.
    for attempt in range(3):
        try:
            return await asyncio.wait_for(
                session.ws_connect(SERVER + "/v3/provisioning_session"), timeout=14
            )
        except WSServerHandshakeError as exc:
            if exc.status not in (502, 503, 504):
                raise
            LOG.warning("Upstream handshake returned HTTP %d", exc.status)
        except (ClientError, TimeoutError) as exc:
            LOG.warning("Upstream handshake failed: %s", type(exc).__name__)
        if attempt < 2:
            await asyncio.sleep(1)
    raise TimeoutError("Upstream unavailable")


async def forward(source, target):
    async for message in source:
        if message.type == WSMsgType.TEXT:
            await target.send_str(message.data)
        elif message.type == WSMsgType.BINARY:
            await target.send_bytes(message.data)
        else:
            break


async def provisioning(request):
    # AltServer allows much longer for the first message than for the HTTP upgrade.
    local = web.WebSocketResponse()
    await local.prepare(request)
    try:
        upstream = await open_upstream(request.app[SESSION])
        LOG.info("Upstream WebSocket connected")
        try:
            tasks = [asyncio.create_task(forward(a, b)) for a, b in
                     ((local, upstream), (upstream, local))]
            try:
                await asyncio.wait(tasks, timeout=120, return_when=asyncio.FIRST_COMPLETED)
            finally:
                for task in tasks:
                    task.cancel()
                await asyncio.gather(*tasks, return_exceptions=True)
        finally:
            await upstream.close()
    except (ClientError, TimeoutError, OSError) as exc:
        LOG.warning("Provisioning transport closed: %s", type(exc).__name__)
        with suppress(ConnectionError):
            await local.close(code=1011)
    finally:
        await local.close()
    return local


def make_app():
    app = web.Application()
    app.cleanup_ctx.append(client)
    app.router.add_get("/v3/client_info", http)
    app.router.add_post("/v3/get_headers", http)
    app.router.add_get("/v3/provisioning_session", provisioning)
    return app


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    web.run_app(make_app(), host="127.0.0.1", port=18947, access_log=None)

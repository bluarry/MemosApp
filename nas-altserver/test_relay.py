import asyncio
import unittest

from aiohttp import web
from aiohttp.test_utils import TestClient, TestServer

import anisette_relay as relay


class RelayTest(unittest.IsolatedAsyncioTestCase):
    async def test_slow_upgrade_and_retry(self):
        attempts = 0
        gate = asyncio.Event()

        async def upstream(request):
            nonlocal attempts
            attempts += 1
            if attempts == 1:
                raise web.HTTPBadGateway()
            await gate.wait()
            ws = web.WebSocketResponse()
            await ws.prepare(request)
            await ws.send_str("ready")
            await ws.send_str(await ws.receive_str())
            await ws.close()
            return ws

        app = web.Application()
        app.router.add_get("/v3/provisioning_session", upstream)
        async with TestServer(app) as server, TestClient(TestServer(relay.make_app())) as client:
            original = relay.SERVER
            self.addCleanup(setattr, relay, "SERVER", original)
            relay.SERVER = str(server.make_url("/")).rstrip("/")
            ws = await asyncio.wait_for(client.ws_connect("/v3/provisioning_session"), 1)
            gate.set()
            self.assertEqual(await ws.receive_str(timeout=5), "ready")
            await ws.send_str("test")
            self.assertEqual(await ws.receive_str(timeout=5), "test")
            self.assertEqual(attempts, 2)
            await ws.close()
            self.assertEqual((await client.get("/")).status, 404)


if __name__ == "__main__":
    unittest.main()

# NAS AltServer 运维与新增设备

适用于按[部署指南](./README.md)安装的三服务环境。**已有的 iPhone、iPad 日常续签只需连家庭 Wi-Fi，Windows 可以关机。** 新设备先在原 Windows 电脑上用线信任电脑、开启 Wi-Fi 同步、安装 AltStore，再把这台设备的配对记录加到 NAS。虚拟机无需 USB 直通，也无需安装 LocalDevVPN。

- 日常检查先看[第 1 节](#check)。换机或增加设备按[第 2 节](#add)到[第 4 节](#verify)操作。
- 刷新异常查[故障表](#trouble)。升级或迁移前看[备份和回退](#maintenance)。
- 全新部署另见[部署与续签](./README.md)。NAS 已有配对时，**不要重复执行空目录首次导入**。

<a id="check"></a>
## 1. 登录 NAS 并检查服务

下文以 `user@nas.example` 代表你的 SSH 目标。请换成实际用户和已核实的 NAS 地址。首次连接时核对 SSH 主机指纹。

~~~powershell
ssh user@nas.example
~~~

下面的 Linux 命令都在同一个目录执行。重新登录后先执行第一行。

~~~sh
cd ~/nas-altserver
ip -brief -4 addr
docker compose config -q && docker compose ps
docker compose exec -T altserver avahi-browse -rtp _altserver._tcp | grep '^=' | cut -d\; -f1-3,7-9
ss -ltnp | grep -E 'AltServer|18947'
docker compose exec -T altserver sh -c 'for id in $(idevice_id -n); do timeout 8 ideviceinfo -n -u "$id" -k ProductType; done'
~~~

| 检查项 | 正常结果 |
| --- | --- |
| 网络 | `.env` 指定的网卡及地址与 `ip` 输出吻合，设备和 NAS 在同一子网。建议为 NAS 保留地址。 |
| `netmuxd` | `healthy`。通过 Wi-Fi 识别已配对设备，与 AltServer 共享 `./data/mux/usbmuxd`。健康检查只证明套接字存在。 |
| `anisette-relay` | `healthy`，仅在 `127.0.0.1:18947` 监听，供本机 AltServer 连接上游签名辅助服务。 |
| `altserver` | `Up`。Bonjour 的 `altserver-nas.local` 指向 NAS 的局域网地址，广播端口与 `ss` 中 AltServer 的监听端口相同。端口可能随重启变化。 |
| 无线配对 | 解锁设备后，最后一行命令能逐台读到型号。 |

**不要用 telnet、nc 或 Test-NetConnection 测试 AltServer 的动态端口。** 这个版本遇到空连接可能不断刷日志。用上面的广播和监听检查，再做一次真实刷新。

<a id="add"></a>
## 2. 在 Windows 为新设备开启 Wi-Fi 同步并安装 AltStore

### 2.1 连接并确认目标设备

1. 使用之前给 iPad 和 iPhone 配对的那台 Windows 电脑。一次只接一台新设备，用支持数据传输的线连接，解锁后点「信任」并输入设备锁屏密码。
2. 在爱思助手的设备信息里复制 **UDID（设备标识符）**，或在 iTunes 摘要页点序列号切换到 UDID。请勿使用序列号、IMEI 或 Apple 账号代替。后面两步在同一个 PowerShell 窗口完成。
3. 如果电脑看不到设备，先解决数据线、信任提示和 Apple 移动设备驱动问题。确认 Windows 识别到目标设备后再往下走。

~~~powershell
$udid = (Read-Host '粘贴新设备的 UDID').Trim()
if ($udid -notmatch '^(?:[0-9a-f]{8}-[0-9a-f]{16}|[0-9a-f]{40})$') { throw 'UDID 格式不对' }
~~~

### 2.2 每台设备单独开启，以下三种方法任选一种

**命令行方法**适合已卸载 iTunes、驱动仍可用的 Windows。需要安装 `uv` 并能下载依赖。先读状态，若显示 `false` 再执行第二段。

~~~powershell
$env:PYTHONUTF8 = '1'
$wifiArgs = @(
    'tool', 'run', '--quiet',
    '--python', '3.12', '--from', 'pymobiledevice3==11.75.0',
    'pymobiledevice3', 'lockdown', 'wifi-connections', '--udid', $udid
)
uv @wifiArgs
~~~

~~~powershell
uv @wifiArgs on
if ($LASTEXITCODE -ne 0) { throw '开启失败，请检查 USB 连接和信任状态' }
uv @wifiArgs
~~~

以读回的 `"EnableWifiConnections": true` 为准。命令仅设置该设备允许无线连接，无需发起整机备份。

- [iTunes](https://support.apple.com/zh-cn/guide/itunes/itns3751d862/12.13/windows/10) 左上角「音乐」右侧点小设备图标 →「摘要」→ 向下找到「选项」→ 勾选「通过 Wi-Fi 与此 iPhone / iPad 同步」→ 右下角「应用」。若顶部显示「正在备份」，等这轮同步结束再拔线。日常续签不用点「同步」。
- [Apple 设备](https://support.apple.com/zh-cn/guide/devices-windows/mchl388b22c3/1.4/windows/10) 左栏选新设备 →「常规」→「接入 Wi-Fi 时显示此设备」→「应用」。

### 2.3 安装手机端应用

设备上已有可打开的 AltStore Classic 可跳过安装。新装参考 [Windows 官方指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) 和 [AltServer 下载](https://cdn.altstore.io/file/altstore/altinstaller.zip)。

1. 以管理员身份运行 Windows AltServer，点右下角托盘图标 → **Install AltStore** → 选新设备。仅在安装窗口完成自己的 Apple 账号验证。无需把密码或验证码写入 NAS。
2. 若下载阶段出现 `request session timeout`，可从 [AltStore 官方源](https://apps.altstore.io/) 找到 AltStore Classic 对应版本的 `downloadURL`，先下载 IPA。按住 Shift 点击托盘里的 AltServer → **Sideload .ipa…** → 选设备和本地 IPA。
3. 设备上打开「设置 → 通用 → VPN 与设备管理」，信任自己账号对应的开发者。iOS / iPadOS 16 及以上按提示在「设置 → 隐私与安全性 → 开发者模式」开启并重启确认。打开 AltStore，允许本地网络。

<a id="pair"></a>
## 3. 只向 NAS 新增这一台的配对记录

**Wi-Fi 同步和 NAS 配对两项都要做。** Windows 上的线只能让 Windows 直接访问设备。NAS 要通过 Wi-Fi 识别设备，还需要 Windows 已生成的 `C:\ProgramData\Apple\Lockdown\<UDID>.plist`。其中含配对私钥，仅传到自己的 NAS，禁止上传到仓库或聊天。

新增时无需停服。若要更换旧记录，先按[第 6 节](#maintenance)备份。回到第 2 节设置过 `$udid` 的 Windows PowerShell，确认 `python --version` 为 Python 3.9 或以上，且 NAS 端有 Python 3，能通过 SSH 登录并写入部署目录。下方按 `~/nas-altserver` 部署，若使用其他目录请修改变量 `d`。下面整段一次粘贴执行。它核对 Windows、设备记录和 NAS 的 `SystemBUID`，只新增文件，保留已有设备和 `SystemConfiguration.plist`。

~~~powershell
$env:NEW_DEVICE_UDID = $udid
$env:NAS_TARGET = (Read-Host '输入你已核实的 NAS 登录目标 user@host').Trim()
@'
import os, pathlib, plistlib, re, shlex, subprocess
dest = os.environ.get("NAS_TARGET", "")
if not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*", dest):
    raise SystemExit("Expected user@hostname or user@IPv4")
u = os.environ.get("NEW_DEVICE_UDID", "")
if not re.fullmatch(r"(?:[0-9a-f]{8}-[0-9a-f]{16}|[0-9a-f]{40})", u, re.I):
    raise SystemExit("Invalid UDID")
root = pathlib.Path(os.environ["ProgramData"]) / "Apple" / "Lockdown"
source = next((p for p in root.glob("*.plist") if p.stem.lower() == u.lower()), None)
if not source:
    raise SystemExit("Record not found")
raw = source.read_bytes()
record = plistlib.loads(raw)
host = plistlib.loads((root / "SystemConfiguration.plist").read_bytes())
if not record.get("SystemBUID") or record["SystemBUID"] != host.get("SystemBUID"):
    raise SystemExit("Windows identity mismatch")
if not record.get("WiFiMACAddress") or not record.get("HostPrivateKey"):
    raise SystemExit("Incomplete pairing record")
remote = """
import os, pathlib, plistlib, sys, tempfile
d = pathlib.Path.home() / 'nas-altserver/data/pairing'
host = plistlib.loads((d / 'SystemConfiguration.plist').read_bytes())
raw = sys.stdin.buffer.read()
if not host.get('SystemBUID') or plistlib.loads(raw).get('SystemBUID') != host['SystemBUID']:
    raise SystemExit('NAS identity mismatch')
target = d / sys.argv[1]
if any(p.name.lower() == target.name.lower() for p in d.iterdir()):
    raise SystemExit('Already paired - nothing changed')
with tempfile.NamedTemporaryFile(dir=d) as f:
    os.fchmod(f.fileno(), 0o600)
    f.write(raw)
    f.flush()
    os.link(f.name, target)
print('Added one device')
"""
cmd = "python3 -c " + shlex.quote(remote) + " " + shlex.quote(source.name)
subprocess.run(["ssh", "-T", "-o", "StrictHostKeyChecking=yes", dest, cmd], input=raw, check=True)
'@ | python -
~~~

- `Added one device` 表示已新增。`Already paired` 表示同名记录已存在，直接做第 4 节验证。两种情况通常都无需重启。
- `Record not found` 或找不到文件时核对 UDID 和电脑上的信任状态。`PermissionError` 时换管理员 PowerShell，从第 2.1 节重新设置 UDID。
- `identity mismatch` 表示配对主机身份不一致。先找回原来的 Windows 配对环境。不要覆盖 NAS 的主机配置，否则原设备也可能无法续签。
- 同一设备抹除或重置信任后若旧记录确实失效，先备份，核对 UDID，只把该设备的旧文件移到配对目录外的受保护位置，重新信任并导入。保留其他设备记录。换机后先验收新机，再移出已退役设备的记录。

<a id="verify"></a>
## 4. 拔线验收和自动续签

1. 在 Windows 托盘退出 AltServer，拔掉数据线。设备保持解锁，进「设置 → 无线局域网」关开一次，重新连家庭 Wi-Fi。暂时关掉 AltStore 设置里的 **Prefer Remote Server**（如有）。
2. 在 NAS 重跑[第 1 节](#check)最后一行。应能读出新机型号，也能读到当前在线的老设备。若只见老设备，先看第 5 节。
3. 在设备上重新打开 AltStore → **My Apps**，先点 AltStore 旁的剩余天数刷新。点 **＋** 选择已下载的 [Memos Release IPA](https://github.com/bluarry/MemosApp/releases)，安装后单独刷新它。检查两项有效期都回到约 7 天，且应用可打开。两项都正常后再试 **Refresh All**。
4. 每台设备分别开启 **AltStore → Settings → Background Refresh**、系统「设置 → 通用 → 后台 App 刷新」中的 AltStore，以及「设置 → 隐私与安全性 → 本地网络」中的 AltStore。保持虚拟机和 Docker 运行，定期回家连接 Wi-Fi。
5. 免费账户按 7 天有效期管理。[后台刷新由 AltStore 发起](https://faq.altstore.io/altstore-classic/your-altstore)，时间取决于系统调度。记录手动刷新后的到期时间，之后几天不手动刷新，观察到期时间是否自行延后。若只剩 1～2 天或即将出远门，先手动刷新。AltStore 本身已过期打不开时，用原账号在 Windows 重新安装 AltStore，再刷新其他应用。

**后台自动续签仍需按设备观察**。NAS 不需要定时任务，续签只延长当前版本的有效期，更新 Memos 需另行导入新版 IPA。

<a id="trouble"></a>
## 5. 刷新失败怎么查

在 NAS 先看最近日志，再在设备上单独点一次刷新。跟踪日志用 Ctrl+C 退出。日志可能含设备标识和账号信息，分享前先脱敏。

~~~sh
docker compose logs --since 5m --tail 60 netmuxd altserver anisette-relay
docker compose logs -f --tail 10 altserver anisette-relay
~~~

需要区分无线发现和上游连接时，第一条查看设备广播的网卡、地址与端口，第二条只检查中转到上游的 HTTP 请求。

~~~sh
docker compose exec -T altserver avahi-browse -rtp _apple-mobdev2._tcp | grep '^=' | cut -d\; -f1-3,8,9
curl -fsS --noproxy '*' -o /dev/null --max-time 30 -w 'HTTP %{http_code}\n' http://127.0.0.1:18947/v3/client_info
~~~

| 现象 | 优先操作 |
| --- | --- |
| `AltServer not found`，NAS 没有新请求 | 检查 AltStore 的本地网络权限、家庭 Wi-Fi、桥接网络、访客隔离及 Bonjour 组播。核对第 1 节的地址和端口。刚重启过服务时，从多任务划掉 AltStore 后重新打开。 |
| 日志有 `AltServer could not find the device` | 安装请求已到 NAS。核对新设备自己的 Wi-Fi 同步开关及配对文件。解锁重连 Wi-Fi，确认第 1 节能读出目标型号。仅看到广播还不足以证明配对成功。 |
| 昨天能用，现在设备列表为空 | 先唤醒并解锁设备，再检查广播。确认同网段且记录有效后，仍未发现设备可在无安装任务时执行 `docker compose restart netmuxd`，等它恢复健康后复查。 |
| `TLS handshake timed out` 或 `opening handshake` | 查看 `anisette-relay` 日志，检查系统时间、DNS 和到 `new.ani.sidestore.io` 的网络。上面第二条应返回 HTTP 200，这只表示该接口可达，仍要做真实刷新。 |
| `Refresh All` 报 `request timeout` | 先分别点 AltStore 和 Memos 旁的剩余天数，等前一个完成再点下一个。单个成功时先保留配对。 |
| `netmuxd` 循环重启，退出码 132 | 旧镜像曾与虚拟机 CPU 指令集不兼容。恢复本项目的通用 x86-64 构建，参考第 6 节。 |
| 续签成功，Memos 客户端连不上自托管服务器 | 单独检查 Memos 的「本地网络」和「无线数据」权限，必要时关开权限后重试。 |

<a id="maintenance"></a>
## 6. 日常维护、备份和回退

要确认容器实际使用的构建提交，或改用固定版本，请看[镜像构建与用法](./images.md)。

更换地址或网卡时，更新 `.env` 的 `NAS_ALTSERVER_LAN` 和 `NAS_ALTSERVER_INTERFACE`，再重新创建服务。

**日常启停**。三个服务均为 `restart: unless-stopped`。虚拟机重启后先检查第 1 节。需要暂停服务时执行 `docker compose stop`，手动停止过则执行启动命令。配置改动后也用启动命令应用变更。

~~~sh
cd ~/nas-altserver
docker compose config -q && docker compose up -d --pull never --wait --wait-timeout 90
docker compose ps
~~~

**备份**。在没有设备正在安装或刷新时运行。下方命令会短暂停服，退出时自动尝试恢复服务。备份放在 `~/altserver-backups`，含私钥和签名身份，需加密保管，不能放进 Git。`data/mux` 只有运行时套接字，无需备份。

~~~sh
(
  set -eu
  cd ~/nas-altserver
  umask 077
  install -d -m 700 "$HOME/altserver-backups"
  archive="$HOME/altserver-backups/altserver-$(date +%Y%m%d-%H%M%S).tgz"
  set -- compose.yaml data/pairing data/signing
  if [ -f .env ]; then set -- "$@" .env; fi
  trap 'docker compose up -d --pull never --wait --wait-timeout 90' EXIT
  docker compose stop
  tar -czf "$archive" "$@"
  tar -tzf "$archive" >/dev/null && echo "$archive"
)
docker compose ps
~~~

**升级镜像**。稳定运行时无需定期重装。先完成备份，再给正在运行的两份镜像打本地回退标签。中转和 AltServer 共用同一镜像。确认两次打标签都成功后再拉取。

~~~sh
(
  set -eu
  cd ~/nas-altserver
  base=ghcr.io/bluarry/moememosandroid
  for svc in netmuxd altserver; do
    id=$(docker inspect -f '{{.Image}}' "$(docker compose ps -q "$svc")")
    docker image tag "$id" "$base-$svc:before-update"
  done
)
~~~

~~~sh
docker compose pull && docker compose up -d --pull never --wait --wait-timeout 90
docker compose ps
~~~

GHCR 不通时，按[镜像文档中的离线导入步骤](./images.md)使用 GitHub Actions 的 `nas-altserver-linux-amd64` 归档。ARM64 虚拟机请选择对应的 `arm64` 归档。升级后重做第 1、4 节检查。

**升级失败时回退**。仅在刚才两个 `before-update` 标签均已成功创建时执行，避免重复打标签覆盖可用版本。下面仅对本次启动选择旧镜像。

~~~sh
NAS_ALTSERVER_TAG=before-update docker compose up -d --pull never --wait --wait-timeout 90
docker compose ps
~~~

若要持续使用旧镜像，在 Compose 目录的 `.env` 中新增或修改 `NAS_ALTSERVER_TAG=before-update`，保留其他配置。下次升级前移除该固定值。回退镜像不会还原数据。

**恢复备份**。只在数据丢失或迁移时使用。先停止原服务，保留原目录，将可信备份解压到空的 `~/nas-altserver`，确认 `compose.yaml`、`data/pairing` 和 `data/signing` 完整，执行 `install -d -m 700 data/mux` 后启动。若新主机缺少镜像，先拉取或离线导入。避免两台主机同时广播同一个服务名。

# 用 NAS 为 AltStore Classic 提供无线续签

[镜像构建与用法](./images.md) · [运维与新增设备](./operations.md) · [Compose 模板](./compose.yaml)

使用 Windows 先安装 AltStore Classic 和 Moe Memos，再让家里常开的 NAS 接手无线续签。整个流程使用传统局域网 AltServer，无需 LocalDevVPN。免费 Apple 账户的安装描述文件有效期为 7 天。

[AltServer 连接条件](https://faq.altstore.io/altstore-classic/altserver) · [Apple 免费账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account)

## 1. 在 Windows 上完成初装

1. 按官方指南安装 Microsoft Store 版 iTunes。下载 Windows 版 AltServer，解压 AltInstaller.zip 后运行 Setup.exe。用数据线连接并解锁 iPhone，在手机上信任电脑。在 iTunes 的设备摘要里开启 **通过 Wi-Fi 与此 iPhone 同步**，点「应用」。 [AltServer for Windows 官方下载](https://cdn.altstore.io/file/altstore/altinstaller.zip)
2. 从 Windows 托盘选择 **AltServer → Install AltStore → 你的 iPhone**。用免费 Apple 账户完成安装。在手机上信任开发者，并按提示开启开发者模式。
3. 在 iPhone 下载 Moe Memos IPA，从 **AltStore Classic → My Apps → ＋** 导入。打开 Moe Memos 确认可启动。
4. 保持数据线连接，在 AltStore 的 **My Apps → Refresh All** 验证一次有线续签。也可以在同一局域网内拔线测试 Windows 无线续签。如果拔线后 Windows 看不到设备，但设备侧的 Wi-Fi 同步已开启，可以直接进入第 2 节在 NAS 上配对并测试无线续签。

点「应用」保存 Wi-Fi 同步设置后，iTunes 可能立即开始一轮同步。顶部若显示「正在同步」和「正在备份」，说明当前同步包含自动备份。备份位置取决于「自动备份」的选项，选中「本电脑」时会写入 Windows。AltStore 无线续签只需要 Wi-Fi 同步设置生效。如果 iTunes 已在同步，等进度结束再拔线，然后用 AltStore 的 Refresh All 验证。 [Apple 的 iTunes 备份说明](https://support.apple.com/zh-cn/guide/itunes/-itns3280/windows)

[官方 Windows 安装指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) · [在最新发布页下载未签名 IPA](https://github.com/bluarry/MoeMemosAndroid/releases/latest)

<a id="setup"></a>
## 2. 在 NAS 部署三个服务

需要支持 Docker Compose 的 Linux 主机。使用虚拟机时，将网卡设为桥接模式或连接外部虚拟交换机。手机和主机应能在同一局域网中通过 Bonjour 发现对方。请仅在可信局域网内使用，勿将服务端口转发到公网。

将 [compose.yaml](./compose.yaml) 保存到 NAS 的 `~/nas-altserver/compose.yaml`，在该目录执行以下命令查看本机网卡和地址。下文假定你使用同一个有 Docker 操作权限的 SSH 用户。

~~~sh
cd ~/nas-altserver
ip -brief -4 addr
docker compose version
install -d -m 700 data/pairing data/signing data/mux
~~~

在同目录创建 `.env`，用实际网卡名和该网卡的 IPv4 地址及前缀替换示例值。`192.0.2.10` 仅供文档示例使用。请填写主机地址，不能填子网的网络地址。

~~~dotenv
NAS_ALTSERVER_LAN=192.0.2.10/24
NAS_ALTSERVER_INTERFACE=eth0
~~~

`netmuxd` 根据该网段发现已配对设备，`altserver` 在指定网卡广播服务。`anisette-relay` 仅在本机 `127.0.0.1:18947` 监听并连接外部服务 `new.ani.sidestore.io`。中转容器不挂载配对和签名目录。Compose 无需填写 Apple 账户或密码。

~~~sh
docker compose config -q &&
  docker compose pull &&
  docker compose up -d --pull never --wait --wait-timeout 90
docker compose ps
~~~

如果 NAS 无法访问 GHCR，请按[镜像用法](./images.md)下载对应架构的离线包。保留 `data/pairing` 和 `data/signing`，不要将配对文件、身份数据、备份或 `.env` 上传到 GitHub。

<a id="pairing"></a>
## 3. 将配对记录导入虚拟机

**已有配对时**，直接按[新增设备指南](./operations.md#add)在原电脑上为新设备开启 Wi-Fi 同步，再按[单台导入步骤](./operations.md#pair)操作。不要替换 NAS 的主机配对身份。

### 首次部署空目录

**虚拟机无 USB 时，复用已信任的 Windows 配对记录。** iPad / iPhone 的「通过 Wi‑Fi 同步」需要已开启。检查 Windows 的 `C:\ProgramData\Apple\Lockdown` 是否有设备配对记录和 `SystemConfiguration.plist`。记录包含设备配对私钥，只通过 SSH/SFTP 传给自己的虚拟机，存进 `./data/pairing`。

连接时先核对 SSH 主机指纹。下方首次导入示例仅适用于 Windows 上只有一台已配对设备且 NAS 配对目录为空的情况。如果配对过多个设备，需要先确认选中的是目标设备的 `<UDID>.plist`。

~~~powershell
$lockdown = Join-Path $env:ProgramData 'Apple\Lockdown'
$records = @(Get-ChildItem -LiteralPath $lockdown -File | Where-Object {
    $_.Name -match '^(?:[0-9a-f]{8}-[0-9a-f]{16}|[0-9a-f]{40})\.plist$'
})
if ($records.Count -ne 1) { throw '请确认目标设备的 <UDID>.plist 文件' }
$vmTarget = Read-Host '虚拟机的 SSH 用户和内网 IP，例如 user@nas.example'
if ($vmTarget -notmatch '^[a-z0-9_][a-z0-9_.-]*@[a-z0-9][a-z0-9.-]*$') { throw '请使用 user@主机名 或 user@IPv4' }
ssh "$vmTarget" 'umask 077 && mkdir ~/altserver-pairing'
if ($LASTEXITCODE -ne 0) { throw '无法连接虚拟机或创建导入目录' }
scp "$($records[0].FullName)" (Join-Path $lockdown 'SystemConfiguration.plist') "${vmTarget}:~/altserver-pairing/"
~~~

确认两份文件传输成功。若暂存目录已存在，先检查上次的文件，勿混用多次导入的记录。在虚拟机进入 Compose 目录。下面的命令会写入 Windows 的主机配对身份。已有设备时请使用上面的新增设备流程。

~~~sh
cd ~/nas-altserver || exit 1
test -d ./data/pairing &&
  existing=$(ls -A ./data/pairing) && test -z "$existing" &&
  docker compose stop altserver netmuxd &&
  install -m 600 "$HOME"/altserver-pairing/*.plist ./data/pairing/ &&
  docker compose up -d --pull never --wait --wait-timeout 60
~~~

确认导入成功后，请清理自己创建的 `~/altserver-pairing` 暂存目录中的私钥副本。

### 可选的 USB 直连配对

如果 NAS 或虚拟机可以直接接 USB，可改用此方法。先将 [compose.usb.yaml](../../nas-altserver/compose.usb.yaml) 放在同一目录。将 `你的设备UDID` 换成第一条查询命令返回的值。设备弹出「信任」时点确认，必要时重跑 `pair`，直到 `validate` 成功。

~~~sh
docker compose -f compose.yaml -f compose.usb.yaml up -d --pull never
docker compose -f compose.yaml -f compose.usb.yaml exec altserver idevice_id -l
docker compose -f compose.yaml -f compose.usb.yaml exec altserver idevicepair -u '你的设备UDID' pair
docker compose -f compose.yaml -f compose.usb.yaml exec altserver idevicepair -u '你的设备UDID' validate
~~~

### 验收无线连接

退出 Windows 上的 AltServer，拔掉数据线，保持 iPad / iPhone 解锁并连着家庭 Wi‑Fi。在虚拟机运行以下命令，确认输出设备 ID 后，再在设备上点 **AltStore → My Apps → Refresh All**。如果 AltStore 设置里开启了 **Prefer Remote Server**，先关掉。验收时确认两个 App 的有效期都回到约 7 天，再开启后台续签。

~~~sh
docker compose exec altserver idevice_id -n
docker compose logs --since 5m --tail 100 netmuxd altserver
~~~

Windows 已安装好的 AltStore 与 Moe Memos 可以直接用于验证。若容器能从局域网发现设备，但连接时报配对错误，先检查导入的两份文件是否来自同一台已信任的 Windows 主机。

[netmuxd 配对记录与局域网发现](https://github.com/jkcoxson/netmuxd/blob/v0.4.4/src/pairing_file.rs) · [Windows 配对记录位置](https://imazing.com/documentation/iMazing-in-Enterprise-and-Institutional-Environments.pdf#page=6)

## 4. 开启自动续签并检查结果

- 在 iPhone 的 **AltStore → Settings** 开启 **Background Refresh**，同时允许 AltStore 使用 iOS 的「后台 App 刷新」和「本地网络」。
- 保持 NAS 常开并让 Docker 开机启动。模板中的三个服务都有 `restart: unless-stopped`。暂停服务可执行 `docker compose stop`，保留 `./data/pairing` 和 `./data/signing` 以便恢复。
- 手机接入家庭 Wi-Fi 时，由 **AltStore 在后台发起刷新，NAS 提供服务**。iOS 决定后台运行时机。等一天看到剩余天数下降后，再定期看是否自动回升。出门较久前可以手动刷新一次。
- 发布新版 Moe Memos 时，可重新从 GitHub Releases 导入新版 IPA，也可再配置 AltStore Source 提供更新入口。续签会延长现有版本的有效期。

[后台刷新机制](https://faq.altstore.io/altstore-classic/your-altstore) · [新版 IPA 分发](https://faq.altstore.io/developers/updating-apps)

## 5. 常见故障

| 现象 | 排查 |
| --- | --- |
| netmuxd 提示 `Restarting (132)`，AltServer 停留在 `Created` | 在虚拟机运行 `dmesg \| grep netmuxd \| tail`。如果出现 `invalid opcode`，检查 `lscpu` 中是否缺少 AVX。旧版 amd64 镜像启动时会执行 AVX 指令。在 Compose 目录运行 `docker compose pull netmuxd`，然后执行 `docker compose up -d --wait --wait-timeout 60`。离线环境请重新导入新版归档。 |
| 容器运行正常但 Avahi 一直显示 `registering`，主机名后缀不断递增 | 确认已按第 2 节同时配置局域网地址和网卡。执行 `docker compose exec altserver avahi-browse -rtp _altserver._tcp`，应看到 `.env` 中指定的网卡和地址。执行 `docker compose logs netmuxd`，核对日志中的 `device subnet` 是否符合实际网段。 |
| 容器启动时提示 `/dev/bus/usb` 不存在 | 无 USB 的虚拟机使用更新后的默认 `compose.yaml`，通过第 3 节导入 Windows 配对记录。 |
| 插线后 `idevice_id -l` 没输出 | 检查数据线、解锁和信任提示，查看 `docker compose logs --tail 100 netmuxd`。如果宿主已在运行其他 USB 管理服务（例如 usbmuxd），它可能正占用设备。优先把这套部署放到能独占 iPhone USB 的 Linux 虚拟机，或在确认现有服务用途后暂时停用它再试。 |
| 导入配对记录后 `idevice_id -n` 无设备 | 检查虚拟机是否使用桥接网络、设备是否连家庭主 Wi‑Fi、两者是否同一子网，以及访客网络或无线客户端隔离是否拦截 Bonjour。保持设备解锁，重新连接 Wi‑Fi，再查看 netmuxd 日志。 |
| NAS 能看到手机，但 AltStore 找不到 AltServer | 检查 AltStore 的本地网络权限，在 NAS 执行 `docker compose exec altserver avahi-browse -art` 查看 Bonjour 服务，并检查局域网防火墙和容器日志。 |
| 更新或重建容器后突然提示 `AltServer not found` | AltServer 重启时可能更换 TCP 端口。用 `docker compose exec altserver avahi-browse -rtp _altserver._tcp` 检查广播中的 IP 和端口，再用 `ss -ltnp` 核对 AltServer 的监听端口。若一致，先在 iPad 多任务界面划掉 AltStore，再打开并刷新，避免连续重启服务使端口反复变更。 |
| `set_fail_handler: 5: TLS handshake timed out` | 如果日志显示 `Anisette v3: provisioning` 后超时，检查 `docker compose logs --tail 30 altserver anisette-relay`。在 NAS 上执行 `curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:18947/v3/client_info` 检查中转。HTTP 200 只代表这个接口可达，仍须在 iPad 上刷新确认。 |
| `set_fail_handler: 22: The opening handshake timed out` | 确认使用本目录下含中转服务的 Compose 模板及配套镜像。中转日志出现 `Upstream WebSocket connected` 表示本次上游已连接，后续还需完成 Apple 认证和安装。 |
| Apple 登录或签名报错 | 记录错误码和 iOS 版本，用 Windows 官方 AltServer 刷新一次作对照。社区版对 Apple 的认证和 iOS 签名变更比较敏感，部署成功只能证明服务启动，手机刷新成功才证明兼容。 |
| 证书快过期，NAS 仍未跑通 | 用 Windows 官方 AltServer、USB 和原来的 Apple 账户刷新。如果 AltStore 已过期，可先用 Windows AltServer 原位重装 AltStore，再刷新 Moe Memos，避免先卸载 App 导致本地数据丢失。 |

[AltStore 官方故障排查](https://faq.altstore.io/altstore-classic/troubleshooting-guide)

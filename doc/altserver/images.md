# NAS AltServer 镜像构建与用法

本项目为 AltStore Classic 构建两个 Linux 镜像。[示例 Compose](./compose.yaml) 用它们运行三个服务，供 iPhone 和 iPad 通过 Wi-Fi 安装、续签 IPA。日常使用直接拉取镜像，NAS 无需编译。Moe Memos 客户端的 APK 和 IPA 由另一套工作流生成，客户端版本号不能用作镜像标签。

## 1. 镜像和服务

| GHCR 镜像 | Compose 服务 | 用途 |
| --- | --- | --- |
| `ghcr.io/bluarry/moememosandroid-netmuxd` | `netmuxd` | 读取配对记录，通过 mDNS 发现同网段设备，在 `/mux/usbmuxd` 提供 Unix 套接字。 |
| `ghcr.io/bluarry/moememosandroid-altserver` | `altserver` | 用 Avahi 广播 `_altserver._tcp`，接受 AltStore 的安装和续签请求，经共享套接字连接目标设备。 |
| 同上 | `anisette-relay` | 运行镜像内的 `anisette_relay.py`，仅监听 `127.0.0.1:18947`，转接到 `https://new.ani.sidestore.io`，缓解慢网络下的握手超时。 |

**选对 Compose 文件。** 两份配置都使用 Linux 主机网络，虚拟机需桥接到设备所在的家庭局域网。无需给虚拟机直通 USB。

- [本文的 compose.yaml](./compose.yaml) 启动三个服务，适用于需要中转的环境。按[部署步骤](./README.md#setup)配置网卡和地址。
- [仓库的通用配置](../../nas-altserver/compose.yaml) 默认只启动前两个服务。两份配置都支持在同目录的 `.env` 设置 `NAS_ALTSERVER_LAN` 和 `NAS_ALTSERVER_INTERFACE`。

## 2. 在 NAS 上启动

以下命令在 Linux 虚拟机里执行。**现有服务正常时直接看第 3 节**，升级前先按[运维手册](./operations.md#maintenance)备份数据和标记旧镜像。

新建环境先把所选文件放到部署目录，进入该目录后执行以下准备命令。`data/pairing` 存放设备配对私钥，`data/signing` 保存签名服务身份，`data/mux` 存放运行时套接字。前两项需妥善备份，整个 `data` 目录不要提交到仓库。

~~~sh
cd ~/nas-altserver
install -d -m 700 data/pairing data/signing data/mux
uname -m
docker compose config -q && docker compose config --images | sort -u
~~~

### 方式 A　在线从 GHCR 拉取

默认用 `latest`，Docker 按主机架构选择镜像。若需固定到下文核对过的构建，在 `compose.yaml` 同目录的 `.env` 中加入或更新这一行，保留其余配置。

~~~dotenv
NAS_ALTSERVER_TAG=befa3d184bfa464d1e50eab4830a19894dc2b284
~~~

确认配置解析出的两个镜像标签符合预期，再拉取并启动。

~~~sh
docker compose config --images | sort -u
docker compose pull && docker compose up -d --pull never --wait --wait-timeout 90
~~~

### 方式 B　NAS 无法拉取时离线导入

登录 GitHub，打开[已通过测试的构建](https://github.com/bluarry/MoeMemosAndroid/actions/runs/48986528250)，在 **Artifacts** 按 `uname -m` 结果下载一个归档。每份包含对应架构的两个镜像，保留 30 天。过期后可选择同一工作流的新构建。

| 主机架构 | 下载的 Artifact | 解压 ZIP 后传到 NAS 的文件 |
| --- | --- | --- |
| `x86_64` | `nas-altserver-linux-amd64` | `nas-altserver-linux-amd64.tar.gz` |
| `aarch64` | `nas-altserver-linux-arm64` | `nas-altserver-linux-arm64.tar.gz` |

归档内的镜像只带 `latest` 标签。以下命令适用于 x86_64，ARM64 主机将文件名中的 `amd64` 换为 `arm64`。如已在 `.env` 固定其他标签，启动前也需让它与导入标签一致，否则下次重建可能选回旧版本。

~~~sh
docker load -i nas-altserver-linux-amd64.tar.gz &&
  NAS_ALTSERVER_TAG=latest docker compose up -d --pull never --wait --wait-timeout 90
~~~

离线导入只解决下载镜像的问题。实际安装、续签仍需要能访问 Apple 和上游 Anisette 服务。

## 3. 验证运行版本和无线连接

~~~sh
docker compose ps
for svc in $(docker compose config --services); do
  cid=$(docker compose ps -q "$svc")
  if [ -z "$cid" ]; then echo "$svc stopped"; continue; fi
  printf '%s ' "$svc"
  docker image inspect -f '{{.Architecture}} {{index .Config.Labels "org.opencontainers.image.revision"}}' "$(docker inspect -f '{{.Image}}' "$cid")"
done
docker compose exec -T altserver avahi-browse -rtp _altserver._tcp | grep '^=' | cut -d\; -f1-3,7-9
docker compose exec -T altserver sh -c 'for id in $(idevice_id -n); do timeout 8 ideviceinfo -n -u "$id" -k ProductType; done'
~~~

- 三服务配置中应看到 `netmuxd`、`anisette-relay` 为 `healthy`，`altserver` 为 `Up`。广播地址应为 NAS 的局域网地址，服务端口随重启可能改变。
- `latest` 可变，上面的检查按容器实际使用的镜像 ID 读取提交号。
- 首次部署需先[导入设备配对记录](./README.md#pairing)。为已有 NAS [新增设备并开启 Wi-Fi 同步](./operations.md#add)后，拔线、解锁并连接家庭 Wi-Fi，最后一条命令应能读出型号。
- 退出电脑上的 AltServer，在 AltStore → My Apps 单独刷新一项，确认有效期延长。后台刷新由设备端发起。若失败，按[故障表](./operations.md#trouble)区分设备发现、配对和上游连接问题。

## 4. 镜像如何构建和发布

构建源码位于 [`nas-altserver/`](../../nas-altserver/)。将该目录或[镜像工作流](../../.github/workflows/build-nas-altserver-images.yml)的修改推送到 `main` 会触发 **Build NAS AltServer images**。仅推送 Flutter 版本标签不会重建镜像。

1. [Dockerfile](../../nas-altserver/Dockerfile) 使用 Debian trixie 基础镜像，APT 安装步骤使用阿里云源。`netmuxd` 从 v0.4.4 源码编译并应用[局域网补丁](../../nas-altserver/netmuxd-lan.patch)，amd64 使用通用 x86-64 指令集。`altserver` 下载 `ng-2026-11-05` 对应架构的二进制并校验 SHA-256，附带 Avahi、设备诊断工具和中转脚本。
2. GitHub Actions 分别构建 `linux/amd64` 和 `linux/arm64`，测试中转延迟和 HTTP 502、启动通用 Wi-Fi 配置，并在 amd64 额外模拟无 AVX 的 CPU。CI 不连接真实设备。
3. 每种架构导出离线包并推送 `<完整提交 SHA>-amd64` 或 `<完整提交 SHA>-arm64`。两边成功后，发布任务合并成 `latest` 和 `<完整提交 SHA>` 两个多架构标签。两个镜像共用 `NAS_ALTSERVER_TAG`，镜像名前缀由 `NAS_ALTSERVER_IMAGE_BASE` 控制，默认值为 `ghcr.io/bluarry/moememosandroid`。

### 可选　只在本机试构建

在 Linux 的仓库根目录执行，需要 Docker Buildx 和外网。选用独立的本地标签，避免覆盖部署中的 `latest`。以下命令用于本地构建和检查。

~~~sh
(
  set -eu
  cd nas-altserver
  export NAS_ALTSERVER_IMAGE_BASE=local/moememosandroid
  export NAS_ALTSERVER_TAG=test
  for target in netmuxd altserver; do
    docker buildx build --load --target "$target" \
      --label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
      -t "$NAS_ALTSERVER_IMAGE_BASE-$target:$NAS_ALTSERVER_TAG" .
  done
  docker compose config --images
)
~~~

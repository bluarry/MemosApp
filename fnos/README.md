# Moe Memos 飞牛 FPK

飞牛版复用 Flutter 的界面、SQLite 数据模型、附件和 Memos 同步。打包时把 Flutter Web、浏览器用的 SQLite WASM 和静态 Go 服务放进同一个 FPK。飞牛通过统一网关的 Unix Socket 提供桌面入口 `/app/moememos/`。网关部署要求参考飞牛 Native 示例，Manifest 声明 fnOS 版本至少为 `1.1.3100`。 [飞牛 Native 应用示例](https://developer.fnnas.com/docs/examples/native/)

## 安装和使用

1. 从 GitHub Releases 下载 FPK 和 `SHA256SUMS.txt`。也可以从 GitHub Actions 的 **MoeMemos-fnOS** 构建产物下载 ZIP。用 `sha256sum --ignore-missing -c SHA256SUMS.txt` 校验已下载的安装包。 [正式版下载](https://github.com/bluarry/MoeMemosAndroid/releases/latest)
2. 飞牛应用中心选择「手动安装」，上传 NAS 架构对应的 `-fnos-x86.fpk` 或 `-fnos-arm.fpk`。确认来源为你自己的构建，再完成第三方应用安装。
3. 从飞牛桌面打开 **Moe Memos**。可直接新建本地笔记，或在「设置 → 连接 Memos 服务器」填入自己的 Memos 地址和访问令牌。

### 数据和连接

- 本地数据保存在浏览器 IndexedDB，按 fnOS 登录账户分库。同一账号使用不同浏览器、浏览器配置文件、设备或 NAS 访问地址时，各自拥有独立的本地笔记。切换前可在设置中导出 ZIP。多人共用一台电脑时，请为各自账户使用独立浏览器配置文件。
- Memos 同步由当前浏览器直接连接服务器。目标服务位于不同源时，需要允许飞牛入口的来源和 `Authorization` 请求头，也可以将 Memos 配置在同一个 HTTPS 反向代理域名下的独立路径。HTTPS 页面上的 HTTP 服务会受到浏览器限制。
- 浏览器版令牌仅在当前页面内存中保存。刷新或关闭页面后，已保存在本地的笔记仍可阅读，继续同步时需重新输入令牌。双向 TLS 客户端证书由浏览器和系统管理。
- 图片和常见文本可在应用内预览。其他附件通过浏览器下载，分享取决于浏览器支持。手机的系统分享导入入口由原生版提供。
- 卸载 FPK 后浏览器站点数据通常仍在。需要删除本地副本时，请先确认已导出 ZIP，再清理该飞牛站点的数据。

## 本地构建

在 Linux x86_64 环境使用 Flutter `3.50.3`、Go `1.24+` 和飞牛官方 `fnpack 1.2.3`。Windows 可在 WSL 使用 Linux 版工具。仓库根目录执行：

```bash
bash fnos/build-fpk.sh
cd fnos/dist
sha256sum -c SHA256SUMS.txt
```

构建脚本读取 `flutter_app/pubspec.yaml` 的版本，并交叉编译 Linux AMD64、ARM64 服务。输出目录为 `fnos/dist/`。两个安装包用同一份 Web 资源。开发时已经构建出以 `/app/moememos/` 为 base href 且带 `FNOS_GATEWAY=true` 的 Web 目录，可用 `bash fnos/build-fpk.sh --reuse-web` 仅重新打包。

## GitHub Actions

Flutter、FPK 或工作流文件的变更推送到 `main` 时会自动构建，也可在 **Actions → Build fnOS FPK → Run workflow** 手动触发。工作流校验官方 fnpack 下载，运行 Flutter 分析和测试，打包 x86 与 ARM64，并将两个 FPK 和 `SHA256SUMS.txt` 上传到 **MoeMemos-fnOS**。 [工作流源码](../.github/workflows/build-fnos-fpk.yml)

推送与 `flutter_app/pubspec.yaml` 一致的正式版本标签（例如 `v1.0.9`）时，发版工作流会构建同一标签的 FPK，并与 APK、IPA、DEB 一起上传到同一个 GitHub Release。 [发版工作流](../.github/workflows/build-flutter.yml)

## 排查

- 安装时提示平台不匹配，请对照 NAS 架构重新选择 FPK。
- 桌面入口没有加载时，请在应用中心检查是否已启动，并查看应用变量目录 `TRIM_PKGVAR` 下的 `service.log`。通过飞牛桌面进入可以使用统一网关验证登录态。
- 若页面显示本地笔记为空，先核对 NAS 访问地址、飞牛登录账户和浏览器配置文件。已导出的备份可通过应用设置导入。
- 外部 Memos 无法连接时，查看浏览器控制台中的跨域或混合内容错误，并核对服务地址与访问令牌。

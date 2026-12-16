# Memos Flutter

Flutter 版支持自托管 Memos 同步、离线编辑、Markdown 和待办、附件、标签、全文搜索、置顶、归档和写作热图。界面跟随系统深色模式，支持简体中文和英文。Android 可以接收系统分享和选中文本，两端都可分享笔记文本。

首次打开时填写服务器地址和访问令牌。客户端识别 Memos 0.21 的旧路由、0.27–0.31 的版本化路由，以及 26.10 起的日历版本路由。离线更改会保存在已连接账号的同步队列中。打开应用、回到前台或停留在应用中时会自动同步。其他设备也会定时拉取服务器上的更新。

「发现」会分页展示已连接服务器上公开或当前账号可见的笔记。「设置 → 编辑与搜索」可按笔记本开启自动保存和归档搜索。「设置 → 服务器与同步」可查看服务器版本、更新访问令牌、设置新笔记默认可见性和查看同步状态。需要双向 TLS 的 HTTPS 服务器可在连接表单中导入含私钥的 PKCS#12 客户端证书。

「同步删除到服务器」按账号保存，默认开启。关闭后，删除只影响本机，服务器副本会保留，后续同步也不会将其重新显示在本机。修改开关只影响之后的删除操作。

点首页右下角悬浮的「＋」可打开新笔记、搜索和设置。从列表顶部下拉到刷新指示器出现，松手即可同步笔记并刷新当前页面。

在「设置 → 界面 → 底部菜单」勾选要显示的时间线、标签、归档、发现和附件，拖动右侧手柄调整顺序。取消勾选可隐藏页面，从「已隐藏」重新勾选会将它添加到末尾。至少保留一项。点「保存」后，设备会记住顺序，切换笔记本时继续使用。重新打开应用时默认显示第一项。

「附件」汇总当前笔记本中本地保存或已同步的笔记附件，包含归档笔记，排除已删除笔记。可以按图片和其他文件筛选，也可搜索文件名或原笔记正文。图片支持缩放，常见 UTF-8 文本（不超过 1 MiB）支持直接阅读，其他文件可点「用系统打开」。具体可打开的格式取决于系统和已安装的应用。已有底部菜单配置会保留，升级后可手动勾选「附件」。

## 从 Kotlin 版迁移

Flutter APK 的包名为 `me.mudkip.moe_memos`，可与 Kotlin 版并装。连接服务后，可从「设置 → 备份与迁移」导入 Kotlin 版 ZIP 或迁移旧版 Flutter 本地笔记。这些笔记会加入当前账号的同步队列。服务端笔记可通过重新连接对应账号同步。单个新附件上限为 24 MiB，Flutter 版备份处理上限为 96 MiB。

## 构建 Android APK

使用 Flutter 3.50.3、JDK 17、Android SDK 34–36、CMake 和 NDK 28.2.13676358。在仓库根目录执行以下命令。

```sh
cd flutter_app
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build apk --release
```

APK 位于 `build/app/outputs/flutter-apk/app-release.apk`。默认签名用于安装测试。发布签名在构建前通过以下环境变量配置：

- `ANDROID_SIGNING_STORE_FILE`
- `ANDROID_SIGNING_STORE_PASSWORD`
- `ANDROID_SIGNING_KEY_ALIAS`
- `ANDROID_SIGNING_KEY_PASSWORD`

## 构建 iOS IPA

在装有 Xcode 的 macOS 上执行以下命令。用 Xcode 打开 `ios/Runner.xcworkspace`，在 Runner 的 Signing & Capabilities 中选择团队，配置 `me.mudkip.moeMemos` 或团队自己的 Bundle ID 和签名。IPA 位于 `build/ios/ipa/`，Runner 的最低系统版本为 iOS 15。

```sh
cd flutter_app
flutter pub get --enforce-lockfile
flutter build ipa --release
```

可用 `flutter build ipa --release --export-options-plist=/path/to/ExportOptions.plist` 指定 Xcode 导出设置。仅检查 iOS 编译时，可用 `flutter build ios --release --no-codesign`。

[Flutter iOS 发布文档](https://docs.flutter.dev/deployment/ios)

## 构建越狱版 iOS DEB

在装有 Xcode 和 Homebrew 的 macOS 上运行以下命令。把示例版本换成 `pubspec.yaml` 中加号前的版本。

```sh
brew install dpkg
flutter build ios --release --no-codesign
bash tool/package-ios-deb.sh build/ios/iphoneos/Runner.app 1.0.8 build/ios/deb
```

脚本对应用副本做 ad hoc 签名并打包，输出位于 `build/ios/deb/`。按照设备的越狱类型，用支持本地 DEB 的包管理器安装相应文件。

| DEB 后缀 | 适用环境 | 安装位置 |
| --- | --- | --- |
| `ios-rootless.deb` | 标准 Rootless（`iphoneos-arm64`） | `/var/jb/Applications/MoeMemos.app` |
| `ios-rootful.deb` | Rootful（`iphoneos-arm`） | `/Applications/MoeMemos.app` |

设备需处于已越狱状态，系统版本需满足应用当前要求（iOS 15 及以上）。从 IPA 版迁移前，请先在应用内导出笔记备份，以便在 DEB 版恢复。 [Theos 打包说明](https://theos.dev/docs/packaging)

## GitHub Actions

[Build and release Flutter Memos](../.github/workflows/build-flutter.yml) 对 Flutter 修改运行分析、测试和打包。推送与 `pubspec.yaml` 版本一致的标签会自动发布 APK、未签名 IPA、两个越狱版 DEB、两个飞牛 FPK 和覆盖全部安装包的 `SHA256SUMS.txt`。例如 `v1.0.14-beta.1` 发布预发行版，FPK 文件名带预发行后缀，飞牛应用中心显示数字版本 `1.0.14`。已有同名 Release 时，发版任务会失败并保留现有下载文件。原生 Kotlin 版继续使用无 `v` 前缀的标签。

[iOS 构建工作流](../.github/workflows/build-ios.yml) 使用一台 macOS 运行器编译未签名应用并为 DEB 准备签名副本。两个 Ubuntu 任务随后并行封装 IPA 和 DEB。iOS 工作流在推送发版标签、提交相关 Pull Request 或手动触发时运行。普通主干推送继续构建 Android。

发版前可在仓库根目录的 `release-notes/` 下提交与标签同名的 Markdown 文件，例如 [`v1.0.3.md`](../release-notes/v1.0.3.md)。工作流会将文件用作 Release 正文。未提供文件时，由 GitHub 自动生成版本说明。

每次完成面向用户的修改后，递增 `pubspec.yaml` 的版本号和构建号，同时更新飞牛 Manifest 版本，再提交 `main` 并推送对应的正式标签。发版工作流成功后，在 GitHub Releases 核对安装包和校验文件。

需要跨版本覆盖更新时，应配置固定的 Android 发布密钥，并设置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_SIGNING_STORE_PASSWORD`、`ANDROID_SIGNING_KEY_ALIAS` 和 `ANDROID_SIGNING_KEY_PASSWORD`。四项均未配置时，APK 使用运行器的测试签名，各次构建之间可能需要卸载后重新安装。IPA 无需 Apple 签名 Secrets，安装前须自行签名。

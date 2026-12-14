# Moe Memos

## 飞牛 fnOS 版

本项目把 Flutter 应用构建为 **飞牛应用中心可安装的 FPK**。安装后，从飞牛桌面打开 Moe Memos，即可在浏览器使用时间线、标签、归档、附件和 Memos 同步。

| 文件 | 设备 |
| --- | --- |
| `MoeMemos-<版本>-fnos-x86.fpk` | Intel 或 AMD 的 x86_64 飞牛 |
| `MoeMemos-<版本>-fnos-arm.fpk` | ARM64 飞牛 |

在 GitHub Releases 按 NAS 架构下载 FPK，然后在飞牛「应用中心 → 手动安装」上传。安装完成后点击桌面上的 Moe Memos 图标。主干的测试构建可在 Actions 的 **MoeMemos-fnOS** 产物中下载。 [正式版下载](https://github.com/bluarry/MoeMemosAndroid/releases/latest) · [主干构建](https://github.com/bluarry/MoeMemosAndroid/actions/workflows/build-fnos-fpk.yml?query=branch%3Amain)

FPK 内含 Flutter Web 资源和静态 Go 服务，通过飞牛统一网关访问。应用的本地笔记、附件和设置保存在浏览器 IndexedDB，按飞牛账户分开。清理站点数据、更换浏览器或变更访问地址会影响本地笔记的可见性，可用应用内 ZIP 导出和导入迁移。跨设备同步需要连接 Memos 服务。

[飞牛版接入、构建与排障](fnos/README.md)

Moe Memos 是一款面向 Android 和 iOS 的随手记应用。可以把笔记保存在设备上，也可以连接自托管的 Memos 服务器，在多台设备间同步。

[下载最新版](https://github.com/bluarry/MoeMemosAndroid/releases/latest) · [构建与发版说明](flutter_app/README.md) · [上游英文说明](https://github.com/mudkipme/MoeMemosAndroid#readme)

## 功能

- **本地笔记与离线编辑**。打开应用即可使用本地笔记本。连接 Memos 后，离线修改会先保存到设备，恢复连接后可重试同步。
- **Markdown 与待办**。编辑时可切换预览，支持标题、代码、链接、图片和文件附件。待办可在笔记中直接勾选。
- **附件**。在底部「附件」中筛选图片或其他文件，搜索文件名或原笔记内容。点开附件可查看、保存、分享或返回原笔记。如果之前自定义过底部菜单，请在「设置 → 界面 → 底部菜单」勾选「附件」。
- **时间线、标签与搜索**。按时间浏览笔记，用 `#标签` 分类，搜索正文、标签或附件名。常用笔记可以置顶，暂时用不到的笔记可以归档，之后可恢复。
- **写作活动热图**。从首页查看最近 28 天的记录，点选日期即可筛选当天的笔记。
- **自托管 Memos**。使用服务器地址和访问令牌登录，支持切换账号、设置笔记可见范围，并在「发现」页分页浏览服务器上当前账号可见的笔记。
- **系统分享与显示**。Android 可从系统分享菜单接收文本、网页链接和文件，也支持从选中文本创建笔记。两端均可分享笔记文本，支持简体中文、英文和系统深色模式。
- **本地备份**。通过 ZIP 导出和恢复本地笔记、附件及置顶、归档等状态，也可导入原 Kotlin 版导出的本地备份。

## 界面与同步设置

- **底部菜单**。在「设置 → 界面 → 底部菜单」勾选要显示的页面，拖动右侧手柄调整顺序。至少保留一个页面。点「保存」后，设备会记住选择和顺序。隐藏时间线后，仍可用首页右上角的「＋」新建笔记。
- **自动保存与归档搜索**。在「设置 → 编辑与搜索」按笔记本设置。开启自动保存后，编辑中的笔记会保存到设备，已连接的笔记本会在后台同步。开启「搜索包含归档笔记」即可在搜索结果中查看归档笔记。
- **删除同步**。连接服务器后，可在「设置 → 服务器与同步」按账号设置「同步删除到服务器」，默认开启。关闭后，之后删除的笔记只从当前设备移除，服务器保留副本，后续同步也不会让该笔记在本机重新出现。
- **服务器配置**。在「设置 → 服务器与同步」查看服务器版本和同步状态，更新访问令牌，并设置新笔记的默认可见性。需要双向 TLS 时，可以在连接表单中导入 PKCS#12 客户端证书。

## 安装与使用

| 平台 | 适用版本 | 安装包 |
| --- | --- | --- |
| Android | Android 7.0 及以上 | 下载 `MoeMemos-<版本>.apk` 后安装 |
| iOS | iOS 15 及以上 | 下载 `MoeMemos-<版本>-unsigned.ipa`，自行签名后安装 |
| 已越狱的 iOS | iOS 15 及以上 | 选择 `MoeMemos-<版本>-ios-rootless.deb` 或 `MoeMemos-<版本>-ios-rootful.deb`，由越狱环境中的包管理器安装 |

安装包及校验文件 `SHA256SUMS.txt` 随新版本发布。[GitHub Releases](https://github.com/bluarry/MoeMemosAndroid/releases)

使用 AltStore Classic 的 iPhone 和 iPad 用户可以参考 [NAS 无线续签指南](doc/altserver/README.md)，了解如何部署 Docker 镜像、开启 Wi-Fi 同步和新增设备。

- **本地使用**。打开应用，点「新笔记」即可开始记录。
- **连接服务器**。在 Memos 的账号设置中创建访问令牌，再到应用的「设置 → 连接 Memos 服务器」输入地址和令牌。客户端适配 Memos 0.21、0.27–0.31 及 26.10–26.11 系列所用的接口。
- **从原版迁移**。两个 Android 版本可以并装。先在 Kotlin 版导出本地 ZIP 备份，再到 Flutter 版的「设置 → 本地备份 → 从 ZIP 导入」恢复。服务器笔记可通过重新连接同一账号同步。

## 项目来源

本项目基于 [Moe Memos 安卓版](https://github.com/mudkipme/MoeMemosAndroid) 开发。跨平台客户端位于 [`flutter_app/`](flutter_app)，可以作为自托管 [Memos](https://github.com/usememos/memos) 的第三方客户端使用。

[GPLv3 许可证](LICENSE)

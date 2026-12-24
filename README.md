<img src="docs/icon.png" width="88" height="88" alt="OptHop">

# OptHop

用 Option 键在常用 Mac 应用之间切换。记得快捷键就直接按，忘了就按住 Option 查看浮层。

**[下载 OptHop v0.1.0 安装包（ZIP）](https://github.com/HarryQQ/OptHop/releases/download/v0.1.0/OptHop-0.1.0-macOS-arm64.zip)** · [最新发布页](https://github.com/HarryQQ/OptHop/releases/latest)

适用于搭载 **Apple Silicon（M 系列芯片）** 且运行 **macOS 14 或更高版本** 的 Mac，无需安装开发工具。

下载后先按下方说明核对 SHA-256，再解压 ZIP。把 `OptHop.app` 拖入「应用程序」，从那里双击打开。

## 首次打开被 macOS 拦截怎么办？

> [!IMPORTANT]
> **此版本使用 ad-hoc 临时签名，未经 Apple 公证。** 如果 macOS 提示无法验证开发者，或 Apple 无法验证应用是否包含恶意软件，请先关闭提示。仅在信任下载来源且校验值一致时继续。

1. 打开 **苹果菜单  → 系统设置 → 隐私与安全性**，向下滚动到「安全性」。
2. 找到 **OptHop** 的拦截提示，点 **「仍要打开」**。
3. 按系统提示验证身份，在确认框中点 **「打开」**。启动后，点击菜单栏的 **⌥** 即可打开设置。

**找不到「仍要打开」？** 从「应用程序」再次双击 `OptHop.app`，再回到上述设置页。受管理的 Mac 可能需要管理员协助。无需关闭系统安全保护。[Apple 官方说明](https://support.apple.com/zh-cn/102445)

> [!WARNING]
> 如果校验失败，或系统明确提示应用已损坏、将损坏电脑或检测到恶意软件，请停止安装，不要强行打开。

<details>
<summary>如何校验 v0.1.0 安装包的 SHA-256？</summary>

如果 ZIP 保存在「下载」文件夹且未改名，请在终端运行以下命令。输出的前 64 个字符应与下方校验值完全一致。

```bash
shasum -a 256 "$HOME/Downloads/OptHop-0.1.0-macOS-arm64.zip"
```

`ffae29b125354b8aadd8f3311e0fda3c181e59bf61e59983fc8e7646ae5d5511`

</details>

## 首次使用

**首次正常启动会尝试注册为登录项。** 如需批准，请按系统提示操作。可在「设置 → 切换与浮层」或 macOS「登录项」中关闭。关闭后应用不会自动重新开启。登录启动只显示菜单栏图标。

| 操作 | 默认行为 |
| --- | --- |
| ⌥1、⌥2、⌥3 | 分别打开访达、Safari、文本编辑 |
| 按住 ⌥ 约 180 毫秒 | 在指针所在屏幕显示应用，松开即收起 |
| 再按一次当前应用的快捷键 | 隐藏该应用，可在设置中关闭 |
| ⌘, 或菜单栏的「设置」 | 增删应用、重新录制快捷键、排序、备份和恢复 |

支持最多 32 个绑定。每个绑定都需要 Option，可叠加 Shift、Control 或 Command。若组合键已被占用，请暂停占用它的应用或换一个组合。录制时按 Esc 取消。

## 配置与隐私

首次启动从 [config.example.json](config.example.json) 建立个人配置。配置保存在 `~/Library/Application Support/OptHop/`，包括当前的 `config.json` 和上次保存前的 `config.previous.json`。设置中可导入、导出和撤销修改。导出文件可能包含个人应用列表、快捷键和绝对路径，分享前请脱敏。

OptHop 使用 Carbon 注册指定的全局热键，在录制时仅监听本应用的按键。应用图标从本机读取，无需联网、辅助功能或输入监控权限。提交问题时请使用示例配置复现。

## 从源码构建

需要 macOS 14 或更高版本、Swift 6 和 macOS SDK。安装 Xcode 或相应的命令行工具后，在项目根目录运行以下命令。

```bash
bash "build.sh"
open ".build/OptHop.app"
```

构建脚本从 Swift 绘图代码生成图标，编译当前架构的应用并使用 ad-hoc 签名。产物供本机使用，未经 Apple 公证。长期使用时建议先将应用放在固定位置，再启动它。

## 测试

```bash
bash "tests/run.sh"
bash "tests/run.sh" --integration
```

第一条命令验证配置、手势、登录项和设置模型。第二条还会构建应用并执行真实热键测试，需要已登录的桌面会话和 Python 3。请确保 ⌥7、⌥8、⌥9、⌥⇧Y、⌃⌥Y 和 ⌃⌥⇧T 空闲。测试使用独立配置，输出在 `.build/tests/`。

可用独立配置校验快捷键。以下命令会短暂注册热键，随后释放并退出。若已有实例持有这些键，会报告冲突。

```bash
".build/OptHop.app/Contents/MacOS/OptHop" --config "config.example.json" --check
```

`--settings` 打开设置。指定 `--config` 时不会自动注册登录项。交互调试请使用示例的副本，避免修改仓库中的默认配置。

## 许可

项目代码和随附文档使用 [MIT 许可证](LICENSE)。分发时请保留版权声明和许可证。系统框架、第三方应用名称、商标与运行时读取的图标归各自权利人所有。

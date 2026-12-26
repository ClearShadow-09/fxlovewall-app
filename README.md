<div align="center">

<img src="assets/ic_launcher.png" width="120" alt="FxWall">

# 复兴表白墙 · FxWall

**www.fxlovewall.me 的配套客户端 —— 三端通用，原生体验**

[![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20iOS%20%7C%20Windows-4A90D9)](#-下载)
[![Release](https://img.shields.io/github/v/release/ClearShadow-09/fxlovewall-app?color=4A90D9&label=release)](https://github.com/ClearShadow-09/fxlovewall-app/releases/latest)
[![License](https://img.shields.io/badge/License-MIT-green)](LICENSE)

[下载](#-下载) · [功能](#-功能) · [技术栈](#-技术栈) · [自行构建](#-自行构建) · [常见问题](#-常见问题)

</div>

---

## 这是什么

[www.fxlovewall.me](https://www.fxlovewall.me) 是一个校园表白墙站点。这个项目是配套的
**客户端工具** —— 把网页上的内容用更顺手的方式呈现出来，让你在手机上、电脑上都能方便地用。

用 Flutter 写成，一份代码同时支持 **Android / iOS / Windows**。

> [!IMPORTANT]
> **网站关闭公告**：为营造清朗绿色的网络环境，表白墙即将在2个月后关闭，并删除所有数据。之前给墙赞助的可以向站主退款。

它不只是把网页装进壳里 —— 在保留站点全部功能的前提下，重做了界面层：

- 把网页自带的顶栏、搜索框、排序标签收进原生控件
- 卡片、按钮、输入框全部重绘为 Material 3 风格
- 点赞 / 收藏 / 分享 / 评论改成图标 + 数字
- 加入页面过渡、下拉刷新、启动页、新手引导
- 桌面端把底部导航换成可折叠侧边栏

> 客户端只是网页的一个附属工具，不改变站点本身的任何内容与规则。
> 帖子、图片等所有内容的版权归站点及其作者所有。

---

## 🔭 预告：fxlovewall 2

全新的 **fxlovewall 2** 正在筹备中 —— 后续进展会在本仓库公布，敬请期待。

---

## 📥 下载

前往 **[Releases](https://github.com/ClearShadow-09/fxlovewall-app/releases/latest)** 页面下载。

备用链接1：**[Gitee Releases](https://gitee.com/ClearShadow-09/fxlovewall-app/releases)**。

| 平台 | 文件 | 说明 |
|---|---|---|
| **Android** | `fxlovewall-1.3.0-arm.apk` | 推荐。只含 ARM，体积小（约 21 MB） |
| **Android** | `fxlovewall-1.3.0-universal.apk` | 含 x86_64，模拟器或特殊设备用（约 29 MB） |
| **Windows** | `fxlovewall-1.3.0-windows.zip` | 解压后双击 `fxwall.exe` |
| **iOS** | 'fxlovewall-ios-unsigned.ipa'（Actions 产物） | 见下方说明，可自己折腾 |

### 各平台安装说明

<details>
<summary><b>Android</b></summary>

1. 下载 `.apk` 文件
2. 点击安装，系统可能提示「未知来源」—— 在设置里允许即可
3. 从 1.2.0 起支持应用内自动更新：设置 → 检查更新

**最低要求**：Android 7.0（API 24）
</details>

<details>
<summary><b>Windows</b></summary>

1. 下载 `.zip` 并解压到任意目录
2. 双击 `fxwall.exe`

**系统要求**：
- Windows 10 及以上（64 位）
- 需要 **WebView2 运行时**（Windows 11 已预装；Win10 若缺失可从
  [微软官网](https://developer.microsoft.com/microsoft-edge/webview2/) 免费安装）

> 桌面端不支持应用内自动更新 —— 程序无法替换正在运行的自身。
> 检测到新版本时会打开下载页，手动下载覆盖即可。
</details>

<details>
<summary><b>iOS</b></summary>

iOS 端目前只提供ipa文件（之后会放在release里，但这个版本没有经过任何测试，且不再维护，可提供issue，但无人理会），之后有毫无概率提供Testflight链接。

> 📱 可以在**action**里自己下载ipa文件

</details>

---

## ✨ 功能

### 界面

- **两套主题** —— 「软件主题」重绘网页界面；「网页主题」原样显示站点
- **主题色** —— 8 种配色，全局联动（含网页内的链接、按钮、图标）
- **深浅色** —— 跟随系统 / 固定浅色 / 固定深色
- **字号** —— 四档，原生界面与网页文字同步缩放
- **圆角** —— 五档，默认更方（8px）
- **背景图** —— 从相册选图，可调透明度
- **动画** —— 全部 / 关键 / 无动画三档
- **桌面端侧边栏** —— 可折叠，展开 200px / 收起 64px

### 浏览

- 客户端分页（站点本身没有服务端分页，由客户端切片）
- 下拉刷新，带 1 秒过渡且保留背景图
- 搜索、最新 / 最热门切换、手气不错（随机帖）
- 今日幸运物品（原生直连站点接口）
- 返回键二级退出，避免误触

### 交互

- 原生登录 / 注册页（不再走网页表单），登录状态三端同步
- 点赞 / 收藏 / 分享 / 评论：图标 + 数字，空心 ↔ 实心切换
- 分享调起系统分享面板（桌面端为复制链接）
- 未登录时点需要登录的操作会引导到登录页
- 首次启动有新手引导，可跳过

### AI 工具箱（beta）

- 在「其他」页入口，自带 API Key 配置，支持 OpenAI 兼容与 Anthropic 两种协议
- 总结帖子、辅助创作（生成文案可直接回填发帖框）、多轮对话（流式输出）
- 带 cookie 抓取站内帖子内容，支持语音输入
- 初次使用有免责声明与配置引导，所有请求直连用户配置的模型服务

### 更新

- Android / Windows：查 GitHub Releases，有新版本会提示
- Android 支持应用内下载 + 调系统安装器
- Windows 打开下载页手动更新

---

## 🛠 技术栈

| 用途 | 选型 |
|---|---|
| 框架 | Flutter 3.47（Dart 3.13） |
| WebView | Android / iOS：[`zikzak_inappwebview`](https://pub.dev/packages/zikzak_inappwebview) 6.2 · Windows：[`webview_flutter_windows`](https://pub.dev/packages/webview_flutter_windows) 1.3（原生 cookie 持久化） |
| 液态玻璃 | [`liquid_glass_renderer`](https://pub.dev/packages/liquid_glass_renderer) |
| 设置持久化 | `shared_preferences` |
| 图片选择 | `image_picker` |
| 语音输入 | `speech_to_text` |
| 打开外链 | `url_launcher` |
| CI/CD | GitHub Actions |

### 架构要点

```
lib/
├── main.dart               应用入口、主题装配、启动流程
├── state/
│   └── fx_settings.dart    全部设置项（SharedPreferences）
├── theme/
│   ├── fx_colors.dart      色板与主题色派生
│   ├── fx_theme.dart       Material 3 主题构建
│   └── fx_motion.dart      全局动效参数（时长 / 曲线）
├── web/
│   ├── fx_bridge.dart      JSBridge：CSS/JS 注入 + 事件回传
│   ├── fx_web_assets.dart  注入资源加载
│   ├── fx_auth.dart        登录 / 注册 / 会话（原生 HTTP）
│   └── fx_lucky.dart       今日幸运物品（原生直连）
├── ai/                     AI 工具箱（配置 / 客户端 / 抓取 / 对话 / 存储）
├── update/
│   └── fx_update.dart      版本检查与下载
└── ui/
    ├── home_shell.dart     主壳（导航 + 网页层 + 原生页）
    ├── auth_page.dart      登录 / 注册页
    ├── settings_page.dart  设置页
    ├── fx_notice_page.dart 站内须知页
    └── widgets/            通用组件（液态玻璃导航、浮动搜索、标题栏）
```

**注入资源只有一份**：`assets/` 下的 `theme.css` / `pager.js` / `layout_fix.js`
同时被 Android、iOS、Windows 三端加载，改一次三端同时生效。

---

## 🔨 自行构建

### 环境

```bash
flutter --version   # 需要 3.47 及以上
flutter doctor
```

### Android

```bash
flutter pub get
flutter build apk --release --target-platform android-arm,android-arm64
```

产物在 `build/app/outputs/flutter-apk/app-release.apk`。

> 想同时兼容模拟器，加上 `android-x64`：
> `--target-platform android-arm,android-arm64,android-x64`

### Windows

```bash
flutter build windows --release
```

产物在 `build/windows/x64/runner/Release/`，整个目录一起分发。

**前置要求**：Visual Studio 2022 的「使用 C++ 的桌面开发」工作负载。

### iOS

iOS 只能在 macOS 上编译（苹果的限制），因此本项目的 iOS 包由 CI 产出
（未签名 IPA 作为 Actions Artifact 提供）—— 见上方「下载」一节的说明。

---

## ❓ 常见问题

<details>
<summary><b>为什么网页内容和站点不完全一样？</b></summary>

「软件主题」会注入一份 CSS 覆盖站点的默认样式。想看到原汁原味的站点，
在 **设置 → 主题 → 网页主题** 切换即可（该模式下零注入）。
</details>

<details>
<summary><b>点击分享没反应？</b></summary>

分享要读取当前页面的链接，所以先确认网络正常、页面已加载完成。

各平台行为：**Android / iOS** 调起系统分享面板，**Windows** 是复制链接到剪贴板
（桌面系统没有分享面板）。
</details>

<details>
<summary><b>Windows 上网页白屏？</b></summary>

缺少 WebView2 运行时。到
[微软官网](https://developer.microsoft.com/microsoft-edge/webview2/)
下载安装即可（Windows 11 一般已预装）。
</details>

<details>
<summary><b>Android 安装时提示「应用未安装」？</b></summary>

通常是签名冲突 —— 旧版本是用另一个证书签的。卸载旧版再装即可
（注意卸载会丢失登录状态）。
</details>

<details>
<summary><b>iOS 版在哪下载？</b></summary>

iOS 走 GitHub Actions 构建未签名 IPA，可在 Actions 的 Artifacts 中下载；
需要自行签名后才能安装到真机。详见「下载」里的 iOS 说明。
</details>

---

## 🤝 反馈

发现问题或有建议，欢迎到 [Issues](https://github.com/ClearShadow-09/fxlovewall-app/issues) 提。

报告问题时请尽量附上：**平台与系统版本**、**复现步骤**、**预期与实际结果**。
涉及界面错位的，截图会非常有帮助。

---

## 📄 许可

[MIT](LICENSE)

站点及其中所有内容（帖子、图片等）版权归原站点及作者所有，
本项目仅提供客户端实现。

---

<div align="center">

**本项目由 DeepSeek V4.1 Flash 编写**

如果对你有帮助，欢迎点个 ⭐

</div>

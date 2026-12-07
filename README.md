# 📺 DTV

<p align="center">
  <img src="assets/icon/app_icon.svg" width="128" height="128" alt="DTV Logo">
  <br>
  <b>极致纯净的 Zen-iOS 风格全平台影视聚合客户端</b>
  <br>
  <i>「 视界随心，静谧无界 」</i>
</p>

---

## 🎐 设计理念

DTV 基于 [EchoTV](https://github.com/hoowhoami/EchoTV) 并延续其 **Zen-iOS Hybrid** 设计语言，追求物理触感、光学模糊与工业美学的平衡。我们致力于在不同平台提供一致、极简且无干扰的视听交互体验。

- **视觉灵感**：本项目在交互与视觉风格上深受 [LunaTV](https://github.com/MoonTechLab/LunaTV.git) 的启发，并基于 Flutter 全平台特性进行了深度的架构重构与性能优化。

---

## 🌟 核心特性

- 📽️ **影视发现**：深度整合豆瓣数据流，实现个人资源站与精选榜单的智能匹配与聚合展示。
- 🛡️ **HLS 广告拦截**：独创本地代理重写技术，精准剔除 M3U8 索引中的插播广告分片，还原纯净片源。
- 📺 **订阅式直播**：支持标准 M3U 格式，用户可通过远程 URL 或本地文件自定义订阅个性化频道。
- 🔗 **多源智能聚合**：兼容 AppleCMS (JSON) 标准接口，通过多线程测速与权重算法自动优选最佳线路。
- 🔄 **配置云同步**：支持一键导出完整 JSON 配置或通过远程订阅实现多端同步。
- 👶 **青少年模式**：内置内容过滤引擎，支持自定义关键字拦截，营造绿色观看环境。

> ⚠️ **重要声明**：DTV 是一个纯粹的本地/远程资源管理工具。**本项目不内置、不提供、不分发任何影视资源或直播源。** 所有内容均需由用户自行配置合法来源。

---

## 📱 平台支持

基于 Flutter 构建，实现了真正的全平台一致性视觉与功能体验：

| 平台 | 状态 | 产物格式 | 说明 |
| :--- | :--- | :--- | :--- |
| **macOS** | ✅ 完美支持 | `.dmg` / `.app` | 深度适配 Apple Silicon 与 Intel，支持全屏沉浸模式 |
| **iOS** | ✅ 完美支持 | `.ipa` | 支持 AltStore/Sideloadly 手动签名，适配动态岛 |
| **Android** | ✅ 完美支持 | `.apk` | 适配各架构安装包，支持 Android TV 基础交互 |
| **Windows** | ✅ 完美支持 | `.zip` | 绿色免安装运行，完美窗口化与快捷键支持 |
| **Linux** | ✅ 完美支持 | `.tar.gz` | 基于 GTK+ 构建，适配主流桌面环境 |
| **Web** | ✅ 预览支持 | `HTML/JS` | 基础功能预览，受限于浏览器跨域策略 |

---

## 🛠️ 技术选型

- **核心框架**: [Flutter 3.x](https://flutter.dev/)
- **状态管理**: [Riverpod 3](https://riverpod.dev/) (响应式、类型安全、全局一致性)
- **网络层**: [Dio](https://pub.dev/packages/dio) + 自研本地 HTTP 代理拦截引擎
- **播放引擎**: [Video Player](https://pub.dev/packages/video_player) + [Chewie](https://pub.dev/packages/chewie) (深度定制)
- **路由系统**: [GoRouter](https://pub.dev/packages/go_router) (声明式路由)
- **UI 组件**: 自研 [Zen UI Library](lib/widgets/zen_ui.dart) (支持毛玻璃、物理缩放特效)
- **图标系统**: [Lucide Icons](https://lucide.dev/) (极致线条精简)

---

## 🚀 快速开始

### 从源码运行

将源码包解压后进入包含 `pubspec.yaml` 的目录。项目 CI 使用 Flutter 3.41.4。Android 构建需要 Android SDK、NDK 与 CMake 3.22.1，iOS 需要 macOS、Xcode 和 CocoaPods，Windows 需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载。

```bash
flutter pub get --enforce-lockfile
flutter test
```

iOS 可在 macOS 上从项目目录运行 `bash scripts/build_ios_ipa.sh`，生成未签名 IPA。Android 和 Windows 的 Python 运行环境打包及应用构建命令见 [构建工作流](.github/workflows/release.yml)。这两个平台的海阔小程序使用 `native/hiker_js/` 下的 QuickJS，iOS 使用 WebKit 的独立规则进程。

Android CI 在打包 Python 前运行 `bash scripts/setup_android_sdk.sh`，预装并校验 NDK、SDK 平台、Build Tools 和 CMake，最多尝试三次。当前构建使用 NDK `28.2.13676358`、SDK 36、Build Tools `34.0.0` 和 CMake `3.22.1`。

iOS 工作流默认使用 `macos-15-intel`。GitHub 的 `macos-15` 标签现为 ARM64，可能因容量限制长时间排队；手动运行工作流时可通过 `ios_runner` 选择 Intel 或 ARM64。两种架构都保留单元测试、模拟器启动验证和设备版 IPA 校验。排队期间没有开始编译，取消后需要重新运行工作流。

Android 电视使用带 Leanback 启动入口的 APK。构建工作流校验 APK 内的 ARM 32 位、ARM 64 位和 x86-64 原生库。当前 Flutter 和 Python 3.13 的完整功能以 Android 7.0（API 24）为最低目标。

### 在开发环境启动
```bash
flutter run
```

### 猫爪 JS 源（1.1.6）

打开「设置 → 增强功能 → 猫爪js源」，导入猫爪协议的 `.js` 单文件源。默认启用后，可直接在首页搜索中检索该源资源；也可点「进入」浏览分类、筛选、分页并选择线路播放。支持重命名、停用、删除和 JSON 源配置。导入校验在本地完成，上游网站暂不可用时仍可保存源。

Android、iOS、Windows 构建会准备并随应用提供 Node.js 和源依赖。构建机器先安装 Node.js 22.21.1（含 npm），然后按平台运行：

```bash
python scripts/prepare_catpaw.py --android
# 或 --windows / --ios；iOS 构建脚本会自动调用。
```

脚本通过锁文件安装依赖、核对 Node 下载的 SHA256，并生成 `assets/catpaw/runtime.zip`。Android 使用 NodeMobile 18.20.4，Windows 使用 Node.js 22.21.1。首次运行会把依赖解压到应用私有目录，源缓存与配置分别保存。下载的原生 SDK 和 `node_modules` 不放入源码包，由构建脚本准备。

猫爪搜索使用独立并发队列，较慢或失败的其他源不会挡住已经返回的结果。搜索只有影片 ID 的结果也能打开详情；停用或删除源后再次搜索不会包含该源。上游超时、403、空媒体地址仍取决于对应网站，实际验证结果见 [1.1.6 验证记录](VALIDATION-1.1.6.md)。

---

## 📜 开源协议

本项目遵循 [MIT License](LICENSE) 协议。

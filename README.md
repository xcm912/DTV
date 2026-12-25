<p align="center">
  <img src="assets/icon/app_icon.png" width="112" height="112" alt="DTV Logo">
</p>

<h1 align="center">DTV</h1>

<p align="center">
  <b>全平台影视聚合客户端</b> · 安卓 TV / 安卓手机 / iOS / Windows
  <br>
  <i>豆瓣发现、多源聚合、遥控优先 —— 视界随心，静谧无界</i>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.1.29-blue" alt="Version 1.1.29">
  <img src="https://img.shields.io/badge/Flutter-3.41.4-02569B?logo=flutter" alt="Flutter 3.41.4">
  <img src="https://img.shields.io/badge/platform-Android%20TV%20%7C%20Android%20%7C%20iOS%20%7C%20Windows-lightgrey" alt="Platforms">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License">
</p>

> ⚠️ **重要声明**：DTV 是纯粹的本地/远程资源管理与播放工具，**不内置、不提供、不分发任何影视资源或直播源**。所有内容均需用户自行配置合法来源；导入的第三方源代码（py / JS / 规则）会在本机运行，请只添加你信任的来源。

---

## 目录

- [项目介绍](#项目介绍)
- [功能全表](#功能全表)
- [平台差异](#平台差异)
- [下载与安装](#下载与安装)
- [使用指南](#使用指南)
- [TV 遥控操作说明](#tv-遥控操作说明)
- [播放器说明](#播放器说明)
- [开发与构建](#开发与构建)
- [项目结构](#项目结构)
- [更新记录](#更新记录)
- [免责声明](#免责声明)
- [开源协议](#开源协议)

---

## 项目介绍

DTV 基于 [EchoTV](https://github.com/hoowhoami/EchoTV) 发展，延续其 Zen-iOS 风格设计语言，视觉与交互受 [LunaTV](https://github.com/MoonTechLab/LunaTV) 启发，用 Flutter 一套代码覆盖电视、手机与桌面。

它解决三件事：

1. **发现**：豆瓣榜单与分类筛选找片，海报卡带年份与评分。
2. **聚合**：AppleCMS 采集源、TVBox Python 源、猫爪 JS 源、海阔规则、网页源、iDuanJu 增强源统一搜索、统一详情、统一换源；多源测速优选线路。
3. **播放**：HLS 本地代理去广告、多内核可选（ExoPlayer / MPV / 系统播放器）、选集浮层内换源、直播 M3U；电视端为遥控器专门设计了焦点路径与大按钮详情页。

> 截图：仓库暂未收录界面截图（避免放过期图）。新版界面以 [Releases](https://github.com/xcm912/DTV/releases) 实际安装包为准；欢迎 PR 补充各平台截图到 `docs/screenshots/`。

---

## 功能全表

### 内容发现

| 功能 | 说明 |
| :--- | :--- |
| 豆瓣榜单 | 电影 / 剧集 / 综艺 / 动漫分类，热门 / 最新 / 高分 / 冷门等预设 |
| 四维筛选 | 类型（25 个主流题材，综艺含真人秀/脱口秀/选秀/访谈）、地区（24 个）、年代（逐年到 2000 年 + 90/80/70/60 年代与更早）、排序（综合/热度/评分/最新），筛选始终可见、可与预设叠加 |
| 海报信息 | 卡片显示「年份 · ⭐评分」，无评分显示「暂无评分」；每页 30 条无限滚动 |
| 全局搜索 | 一次搜索聚合全部已启用源（采集源、TVBox、猫爪、海阔、网页源、iDuanJu），慢源/失败源不阻塞已返回结果 |
| 继续观看 | 首页观看记录，断点续播；TV 遥控可达删除与清空 |
| 收藏 | 详情页收藏切换并持久化（TV 详情页主操作排含收藏按钮） |
| 青少年模式 | 自定义关键字过滤，命中关键字的资源被过滤（设置 → 青少年模式） |

### 资源源（均需用户自行添加）

| 源类型 | 添加方式 | 说明 |
| :--- | :--- | :--- |
| AppleCMS 采集源 | 订阅链接 / 手动添加 | JSON 接口多源聚合，测速优选，详情页多线路切换 |
| 配置订阅 | 订阅 URL，支持自动更新 | 一份订阅批量导入源与配置；TV/桌面可手机扫码填链接 |
| TVBox Python 源 | 导入 `.py` 文件（支持多选批量）/ 在线添加 URL / 手机扫码 | 内嵌 CPython 运行 Spider 源；导入做大小与 Spider 类校验；只加信任的源 |
| 猫爪 JS 源 | 导入 `.js` 单文件 | 设置 → 增强功能 → 猫爪js源；接入全局搜索与详情，支持分类/筛选/分页/多线路；内置 Node 运行时 |
| 海阔规则 | 规则导入 | 小程序规则运行（分类、搜索、详情、播放），含口令与云地址处理 |
| 网页源 | 站点发现/添加 | 网页解析类源，独立 SDK 与发现脚本 |
| iDuanJu 增强源 | 插件导入与编辑 | 可编辑域名/UA/Cookie/私有存储，网页登录验证页保存会话，网络日志排查 |
| 直播源 | M3U 远程 URL / 本地文件 | 频道列表、节目单、全屏上下键换台 |

### 播放

| 功能 | 说明 |
| :--- | :--- |
| HLS 去广告 | 本地代理重写 m3u8：片头/片尾/中插广告组、重复广告组、`/ads/` 等路径特征、内置 ikun 等采集源规则；启发式删段过半自动放弃防误杀；直播仅删显式广告标记（CUE/DATERANGE 等）防误删 |
| 本地代理线兼容 | py 源 127.0.0.1 本地代理线只让播放列表过一遍去广告、分片直达本地代理，避免双层代理超时卡死（1.1.22） |
| 选集浮层换源 | 全屏/播放页选集浮层顶部显示播放源行，切换保持集数与进度续播，不用退出换源 |
| 自动连播 / 正倒序 | 选集行行首开关，换集保持全屏 |
| 倍速 / 比例 / 字幕 / 音轨 | 播放设置内切换；MPV 内核支持 ASS 字幕与中文字幕轨优先 |
| 跳过片头片尾 | 播放设置可配（以实际内核与线路支持为准） |
| 弹幕与样式 | 播放设置内开关与样式（数据源以线路提供为准） |
| 画中画 | 系统画中画入口（设备/线路不支持时给出提示） |
| 测速优选 | 多源/多线路测速，自动优选；选定源后停止无谓测速占用起播网络 |

### 设置与数据

| 功能 | 说明 |
| :--- | :--- |
| 播放器设置 | 设置 → 外观与偏好 → 播放器设置，按平台选内核（见[播放器说明](#播放器说明)） |
| 广告拦截设置 | 开关、黑/白名单关键字、采集源广告规则管理 |
| 豆瓣代理 | 豆瓣 API 代理与图片代理可选（官方/镜像 CDN） |
| TMDB 设置 | 设置 → 数据源管理 → TMDB 设置：Api Key / API 代理 / 图片代理可改可测（内置默认）；TV 详情页按片名自动匹配 TMDB 大图海报作背景，匹配不到回退海报背景 |
| 配置同步 | 导出完整 JSON 配置 / 从 JSON 导入 / 远程订阅同步 |
| 分类映射管理 | 采集源分类与本地分类映射 |
| 主题 | 浅色 / 深色 / 跟随系统 |
| 数据重置 | 清除所有数据并重置（二次确认） |

---

## 平台差异

发布包覆盖 Android（电视+手机同一 APK）、iOS、Windows。macOS / Linux 有 Flutter 工程目录，但不在当前发布工作流内，需自行源码构建，属实验性。

| 能力 | 安卓 TV | 安卓手机/平板 | iOS | Windows |
| :--- | :---: | :---: | :---: | :---: |
| 遥控焦点/大按钮详情页 | ✅ 专属 | — | — | — |
| 鼠标/触摸交互 | — | ✅ 触摸 | ✅ 触摸 | ✅ 鼠标+键盘 |
| 播放内核 | ExoPlayer（默认）/ MPV | ExoPlayer（默认）/ MPV | 自动（默认）/ MPV / 系统 | MPV |
| 手机扫码输入（订阅/py 源） | ✅ 显示二维码 | —（本机键盘） | —（本机键盘） | ✅ 显示二维码 |
| TVBox py 源 | ✅ | ✅ | ✅ | ✅（多选批量导入） |
| 猫爪 JS 源 | ✅ NodeMobile | ✅ NodeMobile | ✅ NodeMobile | ✅ Node.js |
| 海阔规则 | ✅ QuickJS | ✅ QuickJS | ✅ WebKit 规则进程 | ✅ QuickJS |
| 鼠标静止自动隐藏 | — | — | — | ✅ 播放 3 秒隐藏 |
| 音量 | 遥控音量键=系统媒体音量，滑杆跟随 | 系统音量 | 系统音量 | 系统/应用内 |

平台隔离原则：TV 遥控逻辑（几何焦点、蓝框高亮、分层返回、大按钮详情页）只在安卓 TV 模式生效，不带到 Windows / iOS / 安卓手机；手机横屏与平板不会被误判为电视。

---

## 下载与安装

到 [Releases](https://github.com/xcm912/DTV/releases) 下载最新版，每版三个包：

| 包 | 文件 | 安装 |
| :--- | :--- | :--- |
| Android | `DTV-Android-test.apk` | 电视/手机直接安装。文件名带 `test` 只是历史命名，实际为固定签名 |
| iOS | `DTV-<版本>-iOS-unsigned.ipa` | 未签名包，需用 AltStore / Sideloadly 等工具自签安装 |
| Windows | `DTV-Windows-x64.zip` | 解压即用，绿色免安装 |

**安卓覆盖安装**：自 1.1.17 起发布包使用固定签名（GitHub Secrets 注入 keystore），新版可直接覆盖安装保留数据。若你装的是更早的调试签名版，第一次换固定签名版需先卸载旧版，之后即可覆盖升级。签名钥匙丢失将无法再覆盖安装，维护者需妥善备份（见 [docs/RELEASING.md](docs/RELEASING.md)）。

**系统要求**：Android 7.0（API 24）及以上（APK 含 ARM 32/64 与 x86-64 原生库，带 Leanback 电视启动入口）；iOS 需自签；Windows x64。

---

## 使用指南

### 添加订阅（推荐起步）

1. 打开「设置 → 数据源管理 → 订阅管理 → 添加订阅」。
2. 填名称与订阅链接（或在 TV/Windows 上用手机扫弹窗左下角二维码，手机填完电视自动添加同步）。
3. 同步完成后回首页搜索或浏览豆瓣分类，点影片进入详情选源播放。

扫码服务为一次性随机 token，弹窗关闭或 5 分钟超时即停；手机与电视需在同一局域网。

### 添加 TVBox Python 源

「TVBox 站源」页三种方式：

- **本地导入**：选择 `.py` 文件，支持多选一次批量导入，带进度、失败逐个列原因。
- **在线添加**：输入 py 源文件 URL 下载导入（2 MB 上限、Spider 类校验、重名自动改名）。
- **扫码添加**：TV/Windows 显示二维码，手机填链接提交。

> py 源是任意 Python 代码，会在本机运行。只导入你信任的来源。

### 添加猫爪 JS / 海阔 / iDuanJu 源

- 猫爪：「设置 → 增强功能 → 猫爪js源」导入 `.js` 单文件，启用后接入全局搜索，也可点「进入」浏览分类。
- 海阔 / 网页源 / iDuanJu：在对应增强功能页导入规则/插件；iDuanJu 支持编辑域名、Cookie 与网页登录验证（403 时进编辑页完成验证后保存会话）。

### 添加直播源

「直播源管理」添加 M3U 远程 URL 或本地文件，直播页选频道播放；全屏上下键换台。

### 配置迁移

「设置 → 配置同步」可导出完整 JSON 配置，在新设备导入；或用远程订阅保持多端一致。

---

## TV 遥控操作说明

电视端详情页为遥控专门重排：进页面焦点停在「▶ 播放 第X集」大按钮，**按一次确认直接全屏**；右上角预览小窗只验源、不抢焦点。

| 按键 | 详情页 | 全屏播放 | 直播全屏 |
| :--- | :--- | :--- | :--- |
| 确认（OK） | 激活当前按钮/选集（选集确认直达全屏播该集） | 暂停/继续（控制栏隐藏时）；激活所选控制按钮 | 同左 |
| 方向键 | 上下逐行换区（播放→选集/换源/收藏→选集行→源站行→简介），左右行内移动 | 左右 ±10 秒（长按加速 30/60 秒）；上下唤出控制栏选设置/选集 | 上下换台；控制栏显示后上下进控制栏 |
| 媒体播放键 | 任意位置直达全屏 | 播放/暂停 | 播放/暂停 |
| 菜单键 | 直达全屏（第二入口） | 打开设置 | 打开设置 |
| 音量 +/− / 静音 | 系统媒体音量 | 系统媒体音量，滑杆/图标跟随 | 同左 |
| 返回 | 上一级 | 先关浮层，再退全屏（焦点回大按钮） | 同左 |
| 频道 +/− | — | 下一集/上一集（媒体键） | 换台 |

其他约定：

- 焦点样式为外圈蓝框、内部透明，不遮挡海报内容；底部常驻按键提示条。
- 换源、退全屏后焦点自动回大播放按钮；左边缘一键回播放按钮。
- 首页：方向键落点为视觉最近元素，从导航右移落第一张观看记录卡；主界面非首页按返回回首页，首页二次确认退出。
- 搜索提交后焦点落第一个结果；弹窗打开自动聚焦首个控件；设置开关整行可获焦确认切换。

---

## 播放器说明

「设置 → 外观与偏好 → 播放器设置」选择内核，切换后下次播放生效：

- **安卓（电视/手机）**：ExoPlayer（默认，硬解与遥控稳定）/ MPV（libmpv，格式兼容与 ASS 字幕更好；电视上遥控操作与 ExoPlayer 一致）。
- **iOS**：自动选择（默认，系统优先、播不了切 MPV）/ MPV / 系统播放器（省电、画中画与后台播放）。
- **Windows**：MPV（libmpv，含画质缩放与缓存调优；无系统原生后端）。

MPV 调优包含精确跳转、点播缓存加大、卡顿暂停缓冲、中文字幕优先与 GBK 字幕兼容等（见 [CHANGELOG-1.1.19.md](CHANGELOG-1.1.19.md)）。

---

## 开发与构建

### 环境

- Flutter **3.41.4**（CI 同版本），Dart SDK ^3.8.1
- Android：Android SDK、NDK `28.2.13676358`、SDK 36、Build Tools `34.0.0`、CMake `3.22.1`（CI 用 `scripts/setup_android_sdk.sh` 预装校验）
- iOS：macOS、Xcode、CocoaPods
- Windows：Visual Studio「使用 C++ 的桌面开发」工作负载
- 猫爪运行时：Node.js 22.21.1（构建机），`python scripts/prepare_catpaw.py --android/--windows/--ios` 生成 `assets/catpaw/runtime.zip`

### 本地运行与测试

```bash
flutter pub get --enforce-lockfile
flutter test
flutter run
```

iOS 未签名 IPA（macOS）：`bash scripts/build_ios_ipa.sh`。Android/Windows 的 Python 运行环境打包命令见 [构建工作流](.github/workflows/release.yml)。

### 发布打包

打包由维护者手动触发 GitHub Actions（`workflow_dispatch`）：

- **Build and release DTV**（`.github/workflows/release.yml`）：构建 Android APK、iOS IPA、Windows ZIP 并发布 Release；iOS 可选 runner（`macos-15-intel` 默认 / `macos-15` ARM64）。
- **Build DTV iOS IPA**（`.github/workflows/ios-ipa.yml`）：单独构建 iOS 未签名 IPA。

安卓固定签名经 GitHub Secrets（`DTV_KEYSTORE_BASE64` / `DTV_KEYSTORE_PASSWORD`）在 CI 注入，仓库内不存放钥匙。发版流程与更新说明规范见 [docs/RELEASING.md](docs/RELEASING.md)。

---

## 项目结构

```
lib/
  core/        主题、TV 模式判定等基础层
  models/      数据模型
  pages/       首页/探索/搜索/详情（含 TV 专属 video_detail_tv.dart）/直播/
               TVBox/猫爪/海阔/iDuanJu/网页源/设置/订阅与源管理
  providers/   Riverpod 状态
  services/    豆瓣、CMS 聚合、TVBox、猫爪、海阔、iDuanJu、直播、
               HLS 去广告代理、播放器内核、扫码输入、测速优选等
  widgets/     播放器与控制层、遥控焦点组件、品牌字标、Zen UI
android/ ios/ windows/ macos/ linux/   各平台工程
native/        海阔 QuickJS、Windows WebView 等原生组件
assets/        图标、海阔/iDuanJu/网页源运行时、猫爪运行时包
scripts/       Android SDK、猫爪运行时、iOS IPA 等构建脚本
test/          单元与 Widget 测试（遥控焦点、去广告、源导入等）
```

技术选型：Flutter + Riverpod 3 + GoRouter + Dio；播放为 video_player（ExoPlayer/系统）与 media_kit（libmpv）双后端；TVBox 源用 serious_python 内嵌 CPython，猫爪源用 NodeMobile/Node.js。

---

## 更新记录

每版专属更新说明见 **[CHANGELOG.md](CHANGELOG.md)**（按版本倒序，每版内容独立撰写，链接到各版详细文件）。最新版 **1.1.29**：TV 详情页去掉左侧长方形海报、预览恢复大尺寸且播放前显示 TMDB 海报占位，播放源/选集 chips 改浅色半透明小尺寸，分类筛选下拉菜单焦点框跟随遥控上下移动。

---

## 免责声明

- DTV 不内置、不提供、不分发任何影视资源、直播源或第三方源代码；所有内容由用户自行配置，合法性与可用性由用户与来源方负责。
- 第三方源（py / JS / 规则 / 插件）为任意代码，会在本机运行并可能接触你填入的 Cookie、Token 等凭据，只应从可信渠道获取。
- 上游站点的 403、域名失效、地区限制与线路故障取决于远端站点与网络出口，本项目不保证任意来源持续可用。
- 本项目仅供学习与个人使用，请遵守所在地法律法规与内容版权要求。

## 开源协议

[MIT License](LICENSE)

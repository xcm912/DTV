# DTV 1.0.28 Android / iOS 构建修复

- 第 35 次运行的 Android 构建因 `ndk;28.2.13676358` 安装失败退出。工作流原先只安装 CMake，现在在 Python 和 Gradle 构建前显式安装 NDK、CMake 和 SDK 平台，按实际文件校验完整性，并在失败时重试。
- NDK/SDK 版本从当前 Flutter 的 Gradle 默认值读取，CMake 版本从项目的 Gradle 配置读取，避免安装版本与构建版本不一致。
- 第 35 次运行的 iOS 作业在排队期间取消，没有编译步骤。GitHub 官方注释提示 ARM64 macOS runner 容量受限；两个 iOS 工作流改为默认 `macos-15-intel`，手动运行时仍可选择 `macos-15`。
- 保留 iOS 单元测试、模拟器和未签名设备 IPA 校验，保留 Android APK 签名、原生库及启动检查。
- 合并探索页布局和对应测试，避免上传旧版测试再次触发 iOS 流程失败。

## 验证结果（2026-12-05）

- 使用 Flutter 3.41.4，在独立目录按 `pubspec.lock` 离线生成依赖，完整 Flutter 回归测试 83 项通过、4 项按平台条件跳过。
- Android SDK 安装脚本通过 6 种场景：正常安装、首次失败后恢复、持续失败、组件不完整、Flutter 版本变化、版本读取失败。
- 两个工作流的 YAML、runner 选项和 Android 安装顺序通过校验；16 个脚本与工作流命令通过 Bash 语法检查。
- 探索页及相关组件静态分析无错误，仅保留一项既有的 Flutter API 弃用提示。
- 本次 Windows 环境没有完成 Android APK 或 iOS IPA 的实际编译；最终安装包和模拟器检查需要在上传补丁后的 GitHub Actions 中验证。

将修复包内容覆盖到 GitHub 仓库根目录（与 `pubspec.yaml` 同级），然后在 Actions 中重新运行 **Build and release DTV**。iOS runner 使用默认的 `macos-15-intel`。单独构建 iOS 可运行 **Build DTV iOS IPA**。

仅重新运行旧作业会沿用旧提交；需要先上传修复内容，再从新版工作流手动发起运行。

补丁包 `DTV-1.0.28-mobile-build-fix.zip` 与完整源码包 `DTV-1.0.28-mobile-build-source.zip` 的文件均直接位于 ZIP 根目录。解压后应能直接看到 `pubspec.yaml`（完整源码包）或 `.github`、`scripts`（补丁包），不要额外套一层文件夹。补丁同时包含此前探索页同步修复。

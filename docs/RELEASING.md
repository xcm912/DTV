# DTV 发版与更新说明规范

本文件是维护约定：每次发版必须写该版专属更新说明，**禁止复制上一版文案、禁止每一版写一样的内容**。

## 每版必做

1. **版本号**：`pubspec.yaml` 的 `version` 升一版（`1.1.x+build`，build 号同步 +1）。
2. **专属更新文件**：新建 `CHANGELOG-1.1.x.md`，只写这一版的真实变更；仓库只保留最新一版的该文件，新版建好后删除上一版 `CHANGELOG-1.1.(x-1).md`（打包 workflow 读当前版文件作 Release 说明，当前版必须保留，旧版详细内容以总索引摘要为准）。包含：
   - 一句话主题（这版解决什么问题 / 新增什么能力）；
   - 新功能：具体到入口位置与操作方式；
   - 修复：写清症状与根因，不写「修复若干问题」这类空话；
   - 平台影响：改了哪个平台、其他平台是否受影响（TV 专属改动必须注明 Win/iOS/手机不变，反之亦然）；
   - 验证边界：自动化测试跑了什么、哪些需真机实测。没在真机验证过的不要写「已修复」，写「待真机验证」。
3. **总索引**：在 [CHANGELOG.md](../CHANGELOG.md) 顶部加该版条目（日期、主题、2–3 句摘要、链接详细文件），并去掉上一版条目的详细文件链接（文件已删，只留摘要文字）。摘要必须与往期不同，提炼该版独有变更。
4. **README 同步**：新功能若改变功能全表/平台差异/操作说明，同步更新 [README.md](../README.md) 对应章节与顶部版本徽章；没有变化则不改，不要为凑数改文案。
5. **Release 说明**：GitHub Release 的说明直接使用该版 `CHANGELOG-1.1.x.md` 内容（可加下载包说明），不复用上一版 Release 文案。

## 打包与发布

- 打包由维护者手动触发 GitHub Actions：**Build and release DTV**（`.github/workflows/release.yml`，`workflow_dispatch`），产出 Android APK / iOS 未签名 IPA / Windows ZIP 三包并发布 Release；单独 iOS 包用 **Build DTV iOS IPA**。
- 安卓固定签名经 GitHub Secrets 注入（`DTV_KEYSTORE_BASE64` / `DTV_KEYSTORE_PASSWORD`），CI 内恢复 keystore 并校验签名。**签名钥匙（.p12 + 密码）必须离线备份**（密码管理器/私密网盘/U 盘），丢失后新版无法覆盖安装旧版；钥匙与密码不进仓库、不进聊天。
- 发布后核实：Release 版本号、三包齐全、安卓签名校验步骤成功，再对外发下载链接。
- iOS 包为未签名 IPA，Release 说明中注明需自签安装；安卓资产名带 `test` 为历史命名，说明中注明实际为固定签名（改名需改 workflow，见下）。

## workflow 改动

`.github/workflows/*.yml` 的修改需要仓库维护者在 GitHub 网页端完成（自动化账号无 workflows 权限）。建议的待改项（维护者手动贴）：

- Release 说明改为读取该版 `CHANGELOG-1.1.x.md`（如 `body_path: CHANGELOG-<版本>.md`），避免每版手写雷同文案；
- 安卓资产名 `DTV-Android-test.apk` 改为 `DTV-Android.apk`，发布说明去掉「测试签名」旧文案。

## 禁止事项

- 禁止把上一版更新说明改个版本号当新版说明。
- 禁止编造未实现/未验证的功能与修复；不确定的标注「实验性」或「待真机验证」。
- 禁止在更新说明里写与代码不符的平台支持（如未发布的 macOS/Linux/Web 包）。

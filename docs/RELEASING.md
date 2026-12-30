# DTV 发版与更新说明规范

本文件是维护约定：每次发版必须写该版专属更新说明，**禁止复制上一版文案、禁止每一版写一样的内容**。

## 更新说明只维护一个文件

更新说明只有 [CHANGELOG.md](../CHANGELOG.md) 一个文件，**不再一个版本建一个 `CHANGELOG-1.1.x.md` 文件**。结构：

- 文件顶部 `<!-- release-notes:start -->` 与 `<!-- release-notes:end -->` 标记之间，是**最新版的详细说明**（`## 1.1.x（日期）— 主题` 开头，子标题用 `###`）。打包 workflow 提取标记之间这一段作 GitHub Release 说明，标记不要删、不要改名。
- 标记下方按版本倒序保留各版一句话到一段的摘要（`## 1.1.x（日期）— 主题` + 摘要）。

写新版时只改这一个文件：

1. 把标记之间的上一版详细段压缩成摘要，移到标记下方最上面（成为倒序第一条旧版摘要）；
2. 把新版详细说明写进标记之间；
3. 摘要与详细说明都必须与往期不同，提炼该版独有变更。

## 每版必做

1. **版本号**：`pubspec.yaml` 的 `version` 升一版（`1.1.x+build`，build 号同步 +1）。
2. **更新说明**：按上节改 `CHANGELOG.md` 一个文件。详细说明包含：
   - 一句话主题（这版解决什么问题 / 新增什么能力）；
   - 新功能：具体到入口位置与操作方式；
   - 修复：写清症状与根因，不写「修复若干问题」这类空话；
   - 平台影响：改了哪个平台、其他平台是否受影响（TV 专属改动必须注明 Win/iOS/手机不变，反之亦然）；
   - 逐项回归清单：已修功能逐项写明验证方式；
   - 验证边界：自动化测试跑了什么、哪些需真机实测。没在真机验证过的不要写「已修复」，写「待真机验证」。
3. **README 同步**：新功能若改变功能全表/平台差异/操作说明，同步更新 [README.md](../README.md) 对应章节与顶部版本徽章；没有变化则不改，不要为凑数改文案。
4. **Release 说明**：GitHub Release 的说明直接使用 `CHANGELOG.md` 顶部标记之间的详细段（workflow 自动提取，可加下载包说明），不复用上一版 Release 文案。

## 打包与发布

- 打包由维护者手动触发 GitHub Actions：**Build and release DTV**（`.github/workflows/release.yml`，`workflow_dispatch`），产出 Android APK / iOS 未签名 IPA / Windows ZIP 三包并发布 Release；单独 iOS 包用 **Build DTV iOS IPA**。
- 安卓固定签名经 GitHub Secrets 注入（`DTV_KEYSTORE_BASE64` / `DTV_KEYSTORE_PASSWORD`），CI 内恢复 keystore 并校验签名。**签名钥匙（.p12 + 密码）必须离线备份**（密码管理器/私密网盘/U 盘），丢失后新版无法覆盖安装旧版；钥匙与密码不进仓库、不进聊天。
- 发布后核实：Release 版本号、三包齐全且文件名带版本号、安卓签名校验步骤成功、Release 说明为该版详细段，再对外发下载链接。
- iOS 包为未签名 IPA，Release 说明中注明需自签安装。

## workflow 改动

`.github/workflows/*.yml` 的修改需要仓库维护者在 GitHub 网页端完成（自动化账号无 workflows 权限）。

Release 说明提取（`release.yml` 的 Prepare release notes 步骤）：从 `CHANGELOG.md` 提取标记之间的详细段，替换原来读 `CHANGELOG-<版本>.md` 的逻辑：

```bash
sed -n '/<!-- release-notes:start -->/,/<!-- release-notes:end -->/p' CHANGELOG.md | sed '1d;$d' > release-notes.md
test -s release-notes.md
```

提取不到（标记被误删）时 `test -s` 让打包直接失败报错，不要静默发空说明或上一版文案。

## 禁止事项

- 禁止把上一版更新说明改个版本号当新版说明。
- 禁止新建 `CHANGELOG-1.1.x.md` 这类一版一个的更新文件。
- 禁止编造未实现/未验证的功能与修复；不确定的标注「实验性」或「待真机验证」。
- 禁止在更新说明里写与代码不符的平台支持（如未发布的 macOS/Linux/Web 包）。

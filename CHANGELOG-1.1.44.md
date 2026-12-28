# DTV 1.1.44 — Win 系统托盘图标空白修复

## 主题
Jason Win 真机截图反馈：右下角系统托盘区 Gemini 图标旁边有个空白位置其实是 DTV，图标不显示，问为什么 Win 版右下角角标没有。

## 根因（代码证据）
托盘初始化给 tray_manager 传的是 Flutter 资产键 `assets/icon/app_icon.png`。tray_manager 的 Windows 实现用 `LoadImage(..., IMAGE_ICON, ..., LR_LOADFROMFILE)` 从文件加载图标，这条路径两个条件都不满足：PNG 不是 ICO 格式；资产键也不是磁盘上的真实文件（打包后资产在 `data/flutter_assets/` 下）。LoadImage 返回 NULL，`Shell_NotifyIcon` 于是添加了一个没有图标的空白托盘位——正是截图里那个空白格。任务栏/窗口图标走 runner 资源 `IDI_APP_ICON`（`windows/runner/resources/app_icon.ico`，9 个尺寸 16–256、32bpp），核查无误，不受影响。

## 修复
- 现有 app logo 的多尺寸 ICO（与 runner 图标同一文件，16/20/24/32/40/48/64/128/256）随资产打包为 `assets/icon/app_icon.ico`。
- Windows 托盘图标改为按可执行文件目录解析真实路径 `data\flutter_assets\assets\icon\app_icon.ico` 再传给 tray_manager，LoadImage 能正常加载，托盘显示 DTV 图标。
- macOS/Linux 托盘仍传原 PNG 资产，不变。

## 平台影响
只改 Windows 托盘图标加载；Win 详情格局、播放路径、任务栏/窗口图标不动，其他平台不变。

## 验证边界
自动化：新增托盘图标路径解析与 ICO 格式/尺寸/与 runner 图标一致性测试；全量 flutter test 与 analyze 通过。Linux 无 Win 真机，托盘图标是否正常显示待 Jason 打包后实测：打开 DTV 看右下角托盘区是否有 DTV 图标、悬停提示与右键菜单照常。

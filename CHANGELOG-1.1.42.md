# DTV 1.1.42 — Win 不可见窗口挡桌面深挖修复

## 主题
Jason 真机再报：Win 端打开 DTV 后、或最小化后，桌面左部约 60% 不能点击文件、不能右键，右侧正常。1.1.38 的最小化修复没有解决，本版深挖根因后换打法。

## 审计结论
全进程只有一个顶层窗口（runner 主窗口）：tray_manager 只在主窗口上挂 Shell_NotifyIcon、不建窗，screen_retriever 不建窗，webview_windows 未在 Windows 注册，media_kit 走纹理不建窗。被挡区域的边界（红线约在屏幕 60%）就是主窗口矩形——窗口矩形还在桌面上方拦截点击，但 Flutter 表面没有在画，看起来不存在。1.1.38 的拦截式强制最小化（SW_FORCEMINIMIZE 后再 SetWindowPos 沉底、且不走 DefWindowProc）本身就可能把已最小化窗口的矩形重新摆回桌面上方、又不触发重绘；托盘 show() 单独 ShowWindow(SW_SHOW) 也能把矩形带回来而不恢复重绘。

## 修复
- **撤销拦截式强制最小化**：SC_MINIMIZE 交回系统默认处理，不再 ShowWindow+SetWindowPos 干预。
- **点击穿透不变式**：窗口只要处于最小化/隐藏状态，就带 WS_EX_TRANSPARENT|WS_EX_LAYERED（alpha 固定 255，只穿透点击不影响绘制）扩展样式，输入守卫 100 ms 定时器持续执法——矩形即使被任何路径（任务栏、Win+D、托盘、插件 ShowWindowAsync）复活到桌面上方，桌面全区域仍可点可右键。恢复/显示时立即摘掉穿透，窗口照常可点。
- **恢复强制重绘**：恢复/最大化/显示时 InvalidateRect + Flutter ForceRedraw，窗口不会以透明矩形回来。
- **不透明擦除背景**：WM_ERASEBKGND 填深色底，Flutter 表面万一空白，窗口也是看得见的深色矩形、可关可最小化，不再是隐形挡板。
- **托盘恢复走 restore**：托盘点击/菜单「显示窗口」在最小化时先 restore 再 show/focus。

## 平台影响
只改 Windows（runner + 托盘恢复路径）。Win 详情格局不动，播放路径不动；TV/手机/平板/iOS 不受影响。

## 验证边界
自动化：C 守卫测试新增穿透不变式与恢复重绘判定断言（需 Windows 编译运行，Linux 未跑）；全量 flutter test 与 analyze 通过。Linux 无 Win 真机，桌面左右点击、最小化/托盘恢复手感待 Jason 实测：打开 DTV 后点桌面左右、最小化后点桌面左右、托盘隐藏/唤回、任务栏恢复。

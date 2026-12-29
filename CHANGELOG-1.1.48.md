# DTV 1.1.48（2026-12-29）— Win 不可见窗口挡桌面复发：改命中测试不变式

## 主题

Jason 真机反馈：Win 版打开使用几分钟后，桌面左侧约三分之二又不能点击、不能右键。1.1.42 的点击穿透不变式真机仍复现，本版撤销它、换不变式，不叠补丁。

## 症状与根因证据

- 被挡区域边界与 DTV 窗口矩形一致，右侧正常：全进程只有一个顶层窗口（托盘只挂图标、screen_retriever 不建窗、webview 未在 Windows 注册、media_kit 走纹理），是本窗口矩形留在桌面上方拦截点击、Flutter 表面没有在画，看起来不存在。
- 1.1.42 不变式本身可疑：最小化/隐藏时给窗口加 `WS_EX_TRANSPARENT|WS_EX_LAYERED` 并 `SetWindowPos(SWP_FRAMECHANGED)` 刷新框架，100 ms 定时器执法。对已最小化窗口刷新框架可能把矩形摆回桌面上方；反复切换 `WS_EX_LAYERED` 可能让 Flutter 合成表面空白，恢复后矩形还在、画面没了。
- 旧判定还漏了一种看不见的状态：Win+D 显示桌面、虚拟桌面切换时窗口被 DWM cloaked，此时 `IsWindowVisible` 为真、`IsIconic` 为假，旧不变式认为窗口可见可点，不做穿透——与「使用中出现」吻合。
- 定时器执法也有时效问题：WM_TIMER 优先级最低，播放时 UI 线程忙，执法可能迟到。

## 改法

- **撤销扩展样式切换**：守卫不再给窗口加 `WS_EX_TRANSPARENT|WS_EX_LAYERED`，也不再对最小化/隐藏/cloaked 窗口 `SetWindowPos` 刷新框架。
- **命中测试不变式**：窗口只要最小化、隐藏或 cloaked，`WM_NCHITTEST` 一律返回 `HTTRANSPARENT`，点击直达桌面。每次点击现查状态（含 `DwmGetWindowAttribute(DWMWA_CLOAKED)`），不依赖定时器、不改样式。
- **残留样式清理**：窗口恢复可见可点后，若还残留插件或旧版留下的穿透样式，定时器/恢复消息时摘掉，避免空白又挡点击。
- **恢复强重绘**：恢复/显示时整窗 `RedrawWindow(RDW_INVALIDATE|RDW_ERASE|RDW_ALLCHILDREN|RDW_UPDATENOW)` 加 Flutter `ForceRedraw`，不以透明矩形回来；不透明擦除背景保留。
- 鼠标捕获释放守卫（拖动/菜单后捕获残留）保持不变。
- 打包链接修复：首次打包（#106）Windows 原生守卫测试工程单独编译守卫源文件时缺 `dwmapi.lib` 链接（`DwmGetWindowAttribute` 未解析，主程序 CMake 已链），守卫源文件加 MSVC `#pragma comment(lib, "dwmapi.lib")`、测试工程 CMake 显式链 dwmapi，版本号不变。
- 打包测试修复：第二次打包（#107）守卫测试 31 项断言 30 过 1 败，唯一失败是首次显示后 50 ms 就断言可见窗口命中正常——测试窗口在未切换到的私有桌面上，DWM 短暂 cloaked（未合成）时穿透本就是正确语义，后续恢复/显示断言（等待 350 ms）全过。测试改为等状态稳定再断言并打印 iconic/visible/cloaked/foreground 原始状态；守卫另加真机保护：前台窗口绝不穿透（防 cloaked 标志陈旧让正在用的窗口点不动，Win+D/虚拟桌面时前台不在本窗口、不受影响）。版本号不变。
- 打包测试修复（二）：第三次打包（#108）同一断言仍败，状态打印 `iconic=1 visible=1 cloaked=0`——前面步骤的 `SC_MINIMIZE` 经 DefWindowProc 真把测试窗口最小化了，而 `SW_SHOW` 不解除最小化，断言时窗口仍是最小化状态，守卫返回穿透是对的。测试序列改为 visible 断言前显式 `SW_RESTORE` 并等 `iconic=0` 稳定再断言，settle 的最小化/恢复周期结束也强制恢复态；守卫真机逻辑未削弱。版本号不变。

## 平台影响

只改 Windows runner（`flutter_window.cpp`、`windows_input_guard.c/h`）。Win 详情格局、播放路径、TV/iOS/手机/平板全部不动。

## 验证边界

- C 守卫测试新增复发场景断言：cloaked 判定必须穿透、使用中可见窗口命中正常、最小化/隐藏命中穿透、守卫不再添加 layered 样式、残留穿透样式在可见时被摘除（需 Windows 编译运行，Linux 未跑）。
- `flutter analyze lib test` 与基线一致零新增；全量 `flutter test` 全绿（结果见交付报告）。
- Linux 无 Win 真机，本版为待真机验证：打开使用几分钟（含播放、全屏进出）后点桌面左右、最小化/Win+D/托盘隐藏后点桌面左右、恢复后 DTV 本身可点可操作。哪一步仍挡，请注明当时 DTV 是最小化、托盘、Win+D 还是使用中。

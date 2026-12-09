# DTV Windows 桌面点击与鼠标捕获修复（2026-12-09）

此包在当前 1.1.9+39 源码上修复 Windows 原生鼠标捕获释放的遗漏，并保留起播、续播及此前所有 iOS/猫爪修复。

## 问题与改动

旧逻辑只在三类窗口消息中检查 `GetCapture()`，且要求捕获窗口的 `GA_ROOTOWNER` 等于主窗口。原生测试复现了：同一进程内没有挂在主窗口所有者链上的辅助窗口持有捕获时，旧逻辑在最小化后仍留下捕获。

新增原生输入守卫按进程识别主界面、子窗口与辅助窗口的捕获。最小化、隐藏、失去激活、取消输入模式时，在插件处理窗口消息前释放捕获，并在插件返回后再次清理。窗口销毁时释放捕获并撤销定时器。

对于丢失鼠标松开事件、之后不再收到激活消息的情况，主窗口每 100 毫秒检查一次残留捕获；没有按住鼠标按键且没有原生菜单/移动/缩放循环时释放。检查在最小化时也执行。正常拖动、菜单操作以及其他进程的捕获保留。实现没有安装全局鼠标或键盘钩子，没有修改系统设置。

输入守卫只在 DTV 窗口消息线程处理本进程捕获，代码位于 windows/runner/windows_input_guard.c 和 .h，原生 runner 在创建和销毁时管理它。

## 验证

MSVC `/W4 /WX` 编译通过。15 项原生/决策测试全部通过：包含未挂在主窗口所有者链上的捕获、旧逻辑遗漏、主界面子窗口捕获、最小化、隐藏、切换应用、取消输入、丢失松开事件、最小化后的定时清理、正常拖动/菜单保护和销毁清理。测试在独立、未切换显示的 Windows desktop 上创建自己的窗口，没有操作用户的桌面软件。

Flutter 完整回归 182 项通过，5 项跳过。Windows 检查脚本的 PowerShell 和 C# Win32 声明编译通过。

Windows 构建流程已加入原生 CMake/CTest，并增强 scripts/verify_windows_minimize.ps1：针对构建出的 DTV 视图发送左右键消息，验证无按键时释放捕获，以及最小化后不再遮挡原窗口位置、还原后没有残留捕获。这一完整应用检查需要在 Windows 构建任务执行。

本机现有便携 C++ 工具链缺少 c1xx/cvtres 等组件，无法本地重新构建完整 DTV.exe；当前交付为经过原生单元和 Flutter 回归验证的源码。不能把独立原生测试视为新 DTV.exe 已在用户桌面完成复测。

## 使用

覆盖包解压到当前源码根目录，与 pubspec.yaml 同级；完整源码包可直接构建。必须重新编译并安装 Windows 版，旧 DTV.exe 不会因替换订阅或 JS 文件而获得这个原生修复。

在完整 MSVC 开发环境中，可独立运行原生测试：

```powershell
cmake -S test/windows_input -B build/windows-input-tests -G "Visual Studio 17 2022" -A x64
cmake --build build/windows-input-tests --config Release
ctest --test-dir build/windows-input-tests -C Release --output-on-failure
```

validation/windows-input-native-test.txt 保留本次测试输出。完整源码与覆盖包已通过 ZIP 完整性和逐文件 SHA-256 验证。

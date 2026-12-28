/// Resolves the tray icon path for the current platform.
///
/// tray_manager's Windows implementation loads the icon with
/// `LoadImage(..., IMAGE_ICON, ..., LR_LOADFROMFILE)`, which requires a
/// real `.ico` file at a real filesystem path. Passing a Flutter asset
/// key such as `assets/icon/app_icon.png` fails twice over: PNG is not
/// an ICO, and the asset key is not a loose file on disk — so LoadImage
/// returns NULL and Windows shows a blank tray slot.
///
/// The multi-size ICO ships as a Flutter asset, so at runtime it lives
/// under `<exe dir>\data\flutter_assets\assets\icon\app_icon.ico`.
String windowsTrayIconPath(String executablePath) {
  final separatorIndex = executablePath.lastIndexOf(RegExp(r'[\\/]'));
  final exeDir = separatorIndex >= 0
      ? executablePath.substring(0, separatorIndex)
      : '.';
  return '$exeDir\\data\\flutter_assets\\assets\\icon\\app_icon.ico';
}

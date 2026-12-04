# WebView2 lifecycle in DTV

This is the Windows plugin and Dart package from webview_windows 0.4.0.
The Windows plugin initializes WebView2 asynchronously, invalidates pending
callbacks during shutdown, and releases texture resources after unregistration.

import 'dart:convert';
import 'dart:io';

/// Windows file picking in an isolated STA subprocess.
///
/// file_selector_windows calls the synchronous Win32 IFileDialog::Show on
/// Flutter's platform thread. On repeated calls the modal dialog can end
/// up hidden behind the rendering window or deadlock on COM apartment
/// contention (DTV also hosts an in-process CPython with many threads),
/// leaving the app apparently frozen until killed. Running the dialog in
/// a short-lived PowerShell STA process keeps the COM modal loop out of
/// the Flutter process entirely; the UI isolate just awaits stdout.
class WindowsFilePicker {
  /// Shows a multi-select open dialog filtered to [extensions] (without
  /// dots). Returns picked paths, or null when the user cancels.
  /// Throws [ProcessException] if the picker subprocess cannot start.
  static Future<List<String>?> pickFiles({
    required List<String> extensions,
    String title = '选择文件',
  }) async {
    final filter = extensions.map((e) => '*.$e').join(';');
    final script =
        '''
Add-Type -AssemblyName System.Windows.Forms
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
\$dialog = New-Object System.Windows.Forms.OpenFileDialog
\$dialog.Title = '${title.replaceAll("'", "''")}'
\$dialog.Filter = '文件 ($filter)|$filter|所有文件 (*.*)|*.*'
\$dialog.Multiselect = \$true
if (\$dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
  \$dialog.FileNames | ForEach-Object { Write-Output \$_ }
}
''';
    final result = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-Command', script],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw ProcessException(
        'powershell.exe',
        const [],
        '文件选择器启动失败：${result.stderr}'.trim(),
        result.exitCode,
      );
    }
    final paths = (result.stdout as String)
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return paths.isEmpty ? null : paths;
  }
}

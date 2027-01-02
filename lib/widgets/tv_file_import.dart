import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/android_tv_provider.dart';

/// One picked import file, already read into memory.
typedef ImportedFile = ({String name, Uint8List bytes});

const _storageChannel = MethodChannel('dtv/file_import');

/// Picks source files for import without ever crashing the app.
///
/// Root cause of the TV crash: `file_selector` on Android launches the
/// system document picker (ACTION_OPEN_DOCUMENT). Many TV boxes ship
/// without DocumentsUI / any file manager, so the launch throws
/// natively and the app dies before Dart can catch anything. The same
/// happened for every enhanced source (TVBox / CatPaw / web / hiker /
/// iDuanJu) because they all used the system picker.
///
/// On TV we therefore never call the system picker: an in-app browser
/// scans the usual places (Download folder, internal storage root,
/// USB volumes) for matching extensions and lets the remote pick.
/// Everywhere else the system picker is kept, but failures are turned
/// into a readable [FormatException] instead of a crash.
/// iOS/macOS file_selector validates the group: without
/// uniformTypeIdentifiers (or allow-all) it throws
/// Invalid argument(s) before the picker opens, which broke
/// every local import on iPhone/iPad (Jason 2027-01-02).
/// public.data covers .py/.js/.html/.json source files;
/// extensions still filter elsewhere and importers validate.
@visibleForTesting
XTypeGroup importTypeGroup(String title, List<String> extensions) =>
    XTypeGroup(
      label: title,
      extensions: extensions,
      mimeTypes: const ['*/*'],
      uniformTypeIdentifiers: const ['public.data'],
    );

Future<List<ImportedFile>> pickImportFiles(
  BuildContext context,
  WidgetRef ref, {
  required List<String> extensions,
  required int maxBytes,
  bool multiple = false,
  String title = '选择要导入的文件',
}) async {
  final isTv = isTvMode(context, ref.read(androidTvProvider).value ?? false);
  if (isTv && Platform.isAndroid) {
    return _pickOnTv(context, extensions, maxBytes, multiple, title);
  }
  try {
    final groups = [importTypeGroup(title, extensions)];
    final files = multiple
        ? await openFiles(acceptedTypeGroups: groups)
        : [await openFile(acceptedTypeGroups: groups)].nonNulls.toList();
    final picked = <ImportedFile>[];
    for (final file in files) {
      if (await file.length() > maxBytes) {
        throw FormatException(
          '${file.name} 超过大小上限（${(maxBytes / 1024 / 1024).toStringAsFixed(0)} MB）',
        );
      }
      picked.add((name: file.name, bytes: await file.readAsBytes()));
    }
    return picked;
  } on FormatException {
    rethrow;
  } catch (error) {
    // No file manager / picker activity, permission denial, plugin
    // failure: report it, never crash.
    throw FormatException(
      '打不开系统文件选择器（$error）。请改用在线链接或手机扫码添加。',
    );
  }
}

Future<List<ImportedFile>> _pickOnTv(
  BuildContext context,
  List<String> extensions,
  int maxBytes,
  bool multiple,
  String title,
) async {
  // Best-effort storage permission on older Android TV; scanning also
  // works without it for world-readable Download/USB locations.
  try {
    await _storageChannel.invokeMethod<bool>('requestStoragePermission');
  } catch (_) {}
  final candidates = await scanImportCandidates(extensions);
  if (!context.mounted) return const [];
  if (candidates.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('没有找到可导入的文件'),
        content: Text(
          '电视的下载文件夹、内部存储和 U 盘里没有 ${extensions.map((e) => '.$e').join(' / ')} 文件。\n\n'
          '可以把文件拷到 U 盘插上电视再试，或者用「在线添加」粘贴链接、手机扫码填写，不用文件也能添加。',
        ),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
    return const [];
  }
  final chosen = await showDialog<List<File>>(
    context: context,
    builder: (context) =>
        _TvFileBrowserDialog(files: candidates, multiple: multiple, title: title),
  );
  if (chosen == null || chosen.isEmpty) return const [];
  final picked = <ImportedFile>[];
  for (final file in chosen) {
    try {
      final length = await file.length();
      if (length > maxBytes) {
        throw FormatException(
          '${file.uri.pathSegments.last} 超过大小上限（${(maxBytes / 1024 / 1024).toStringAsFixed(0)} MB）',
        );
      }
      picked.add((
        name: file.uri.pathSegments.last,
        bytes: await file.readAsBytes(),
      ));
    } on FormatException {
      rethrow;
    } catch (_) {
      throw FormatException('读不了 ${file.path}，请检查 U 盘或文件权限');
    }
  }
  return picked;
}

/// Scans the places a TV user can actually put files. Depth- and
/// count-capped so a huge USB drive cannot hang the import.
@visibleForTesting
Future<List<File>> scanImportCandidates(
  List<String> extensions, {
  List<String>? roots,
}) async {
  final exts = extensions.map((e) => '.${e.toLowerCase()}').toSet();
  final found = <File>[];
  final seen = <String>{};
  Future<void> walk(Directory dir, int depth) async {
    if (depth < 0 || found.length >= 500) return;
    final List<FileSystemEntity> entries;
    try {
      entries = await dir.list(followLinks: false).toList();
    } catch (_) {
      return; // unreadable (scoped storage / no permission): skip quietly
    }
    for (final entry in entries) {
      if (found.length >= 500) return;
      final name = entry.uri.pathSegments
          .where((s) => s.isNotEmpty)
          .lastOrNull;
      if (name == null || name.startsWith('.')) continue;
      if (entry is File) {
        if (exts.any(name.toLowerCase().endsWith) &&
            seen.add(entry.absolute.path)) {
          found.add(entry);
        }
      } else if (entry is Directory && depth > 0) {
        if (name == 'Android' || name == 'data' || name == 'obb') continue;
        await walk(entry, depth - 1);
      }
    }
  }

  for (final root in roots ?? _defaultRoots()) {
    await walk(Directory(root), 2);
  }
  // Newest first: the file the user just copied is on top.
  final stamped = <(File, DateTime)>[];
  for (final file in found) {
    try {
      stamped.add((file, (await file.stat()).modified));
    } catch (_) {
      stamped.add((file, DateTime.fromMillisecondsSinceEpoch(0)));
    }
  }
  stamped.sort((a, b) => b.$2.compareTo(a.$2));
  return [for (final entry in stamped) entry.$1];
}

List<String> _defaultRoots() {
  final roots = <String>[
    '/storage/emulated/0/Download',
    '/sdcard/Download',
    '/storage/emulated/0',
    '/sdcard',
  ];
  // USB volumes show up as siblings under /storage and /mnt/media_rw.
  for (final parent in ['/storage', '/mnt/media_rw', '/mnt/usb']) {
    try {
      for (final entry in Directory(parent).listSync()) {
        if (entry is Directory && !roots.contains(entry.path)) {
          roots.add(entry.path);
        }
      }
    } catch (_) {}
  }
  return roots;
}

class _TvFileBrowserDialog extends StatefulWidget {
  const _TvFileBrowserDialog({
    required this.files,
    required this.multiple,
    required this.title,
  });
  final List<File> files;
  final bool multiple;
  final String title;

  @override
  State<_TvFileBrowserDialog> createState() => _TvFileBrowserDialogState();
}

class _TvFileBrowserDialogState extends State<_TvFileBrowserDialog> {
  final _selected = <File>{};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 640,
        height: 420,
        child: ListView.builder(
          itemCount: widget.files.length,
          itemBuilder: (context, index) {
            final file = widget.files[index];
            final name = file.uri.pathSegments.last;
            final checked = _selected.contains(file);
            return ListTile(
              autofocus: index == 0,
              leading: Icon(
                widget.multiple
                    ? (checked
                          ? Icons.check_box
                          : Icons.check_box_outline_blank)
                    : Icons.insert_drive_file_outlined,
              ),
              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                file.parent.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                if (!widget.multiple) {
                  Navigator.pop(context, [file]);
                } else {
                  setState(
                    () => checked ? _selected.remove(file) : _selected.add(file),
                  );
                }
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (widget.multiple)
          FilledButton(
            onPressed: _selected.isEmpty
                ? null
                : () => Navigator.pop(context, _selected.toList()),
            child: Text('导入所选（${_selected.length}）'),
          ),
      ],
    );
  }
}

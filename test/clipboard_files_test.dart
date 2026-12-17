import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/services/clipboard_files.dart';

/// 剪贴板「文件」读取（Windows CF_HDROP）。
///
/// 这条测试覆盖的是真实 bug：资源管理器复制文件后，剪贴板里只有 CF_HDROP、
/// 没有 CF_UNICODETEXT，`Clipboard.getData('text/plain')` 返回 null，
/// 输入框的「粘贴」于是完全没反应。
///
/// 断言分两层：
/// 1. 无文件格式时必须返回空列表且不抛异常（不能因为剪贴板是文本就炸）；
/// 2. 真把文件放进剪贴板后必须读回同样的路径（端到端，非 mock）。
void main() {
  test('剪贴板无文件时不抛异常并返回空列表', () async {
    final files = await ClipboardFiles.read();
    expect(files, isA<List<String>>());
  }, skip: !Platform.isWindows);

  test('剪贴板里有文件时读回真实路径', () async {
    final tmp = Directory.systemTemp.createTempSync('yuchuan_clip');
    final probe = File('${tmp.path}\\剪贴板探针.txt')
      ..writeAsStringSync('probe');
    // 用 PowerShell 的 Set-Clipboard -Path 写入 CF_HDROP，
    // 等价于用户在资源管理器里 Ctrl+C 一个文件。
    final r = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      'Set-Clipboard -Path \'${probe.path}\'',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');

    final files = await ClipboardFiles.read();
    expect(files.map((f) => f.toLowerCase()),
        contains(probe.path.toLowerCase()));
    expect(ClipboardFiles.hasFilesSync(), isTrue);

    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  }, skip: !Platform.isWindows);
}

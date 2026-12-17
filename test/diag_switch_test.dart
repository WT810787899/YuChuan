import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/services/app_paths.dart';

/// 诊断日志必须能**真正关掉**。
///
/// 反例：以前 diagDir 在拿不到目录时回落到 %TEMP%，于是「关掉诊断」只
/// 关掉了位置、没关掉行为 —— 日志换个盘继续写，用户看到 C 盘又冒出
/// `AppData\Roaming\YuChuan\diag`。
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('diag_switch');
    AppPaths.diagnosticsEnabled = false;
  });

  tearDown(() {
    AppPaths.diagnosticsEnabled = false;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('默认关闭：diagDir 返回 null，调用方必须放弃写入', () {
    expect(AppPaths.diagnosticsEnabled, isFalse);
    expect(AppPaths.diagDir(tmp.path), isNull);
  });

  test('关闭时不会建出 diag 目录', () {
    AppPaths.diagDir(tmp.path);
    expect(Directory('${tmp.path}${Platform.pathSeparator}diag').existsSync(),
        isFalse,
        reason: '关掉诊断就不能在用户盘上留目录');
  });

  test('打开后返回目录并建好', () {
    AppPaths.diagnosticsEnabled = true;
    final dir = AppPaths.diagDir(tmp.path);
    expect(dir, isNotNull);
    expect(Directory(dir!).existsSync(), isTrue);
  });

  test('数据目录为 null 时返回 null（不回落 TEMP）', () {
    AppPaths.diagnosticsEnabled = true;
    expect(AppPaths.diagDir(null), isNull,
        reason: '回落 TEMP 等于关不掉，日志会换个盘继续写');
  });
}

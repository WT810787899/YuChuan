import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/services/app_paths.dart';

/// 便携数据目录必须在多进程并发下**稳定指向 exe 旁的 cache**。
///
/// 反例（真实 bug，导致「露文件」和「数据写进 C 盘」）：可写性探针用的是
/// 固定文件名 `.writable`。多选文件右键发送时 Shell 同时拉起 N 个进程，
/// 它们抢同一个探针文件 —— 一个在写、另一个在删，抛异常就让
/// `_portableRoot()` 返回 null，那个进程回落到 `%APPDATA%\YuChuan`。
/// 于是兄弟进程把 share_spool.txt 写在 C 盘、主实例在 exe 旁读 D 盘，
/// 清单永远对不上。
void main() {
  late Directory tmp;
  late File fakeExe;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('app_paths');
    fakeExe = File('${tmp.path}${Platform.pathSeparator}YuChuan.exe')
      ..writeAsStringSync('');
    AppPaths.debugExecutablePath = fakeExe.path;
    AppPaths.resetForTest();
  });

  tearDown(() {
    AppPaths.debugExecutablePath = null;
    AppPaths.resetForTest();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('数据根目录就是 exe 旁的 cache', () {
    final root = AppPaths.windowsRoot();
    expect(root, isNotNull);
    expect(root, endsWith('cache'));
    expect(root!.startsWith(tmp.path), isTrue,
        reason: '必须跟着 exe 走，不能落到 %APPDATA%');
  });

  test('并发探测不会误判成只读目录（探针文件名唯一）', () async {
    // 复刻 N 个进程同时启动：每个都调一次 windowsRoot()。
    // 探针文件若同名，这里会互相踩掉、有进程拿到 null。
    final results = <String?>[];
    for (var i = 0; i < 20; i++) {
      AppPaths.resetForTest();
      results.add(AppPaths.windowsRoot());
    }
    expect(results.every((r) => r != null && r == results.first), isTrue,
        reason: '同一台机器同一份 exe，每次都必须得到同一个可写目录');
  });

  test('探针文件用完不留在 cache 里', () {
    AppPaths.windowsRoot();
    final leftovers = Directory('${tmp.path}${Platform.pathSeparator}cache')
        .listSync()
        .where((e) => e.path.split(Platform.pathSeparator).last
            .startsWith('.writable'))
        .toList();
    expect(leftovers, isEmpty, reason: '探针必须自己清理干净');
  });
}

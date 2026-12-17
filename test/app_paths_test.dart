import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/services/app_paths.dart';

/// 便携数据目录：Windows 上所有用户数据都落在 `<exe目录>\\cache`，
/// 程序文件夹整体拷走即可带走聊天记录/联系人/设置/收件文件。
///
/// `flutter test` 的宿主是 Flutter SDK 里的 flutter_tester.exe，真实 exe 路径
/// 拿不到，所以用 [AppPaths.debugExecutablePath] 伪造一个 exe 位置。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory fakeApp;

  setUp(() {
    fakeApp = Directory.systemTemp.createTempSync('yuchuan_portable');
    AppPaths.debugExecutablePath =
        '${fakeApp.path}\\YuChuan.exe';
    AppPaths.resetForTest();
  });

  tearDown(() {
    AppPaths.debugExecutablePath = null;
    AppPaths.resetForTest();
    try {
      fakeApp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('数据根目录 = exe 旁的 cache（便携）', () {
    final root = AppPaths.windowsRoot();
    expect(root, isNotNull);
    expect(root, '${fakeApp.path}\\cache');
    expect(Directory(root!).existsSync(), isTrue,
        reason: '解析时就该把目录建好，后续落盘不需要各自 createSync');
  }, skip: !Platform.isWindows);

  test('诊断目录位于数据根目录下且可写（开关打开时）', () {
    // 诊断默认关闭，这里显式打开再验证路径 —— 关闭态的行为由
    // diag_switch_test.dart 单独钉住（返回 null、不建目录）。
    AppPaths.diagnosticsEnabled = true;
    addTearDown(() => AppPaths.diagnosticsEnabled = false);
    final root = AppPaths.windowsRoot();
    final diag = AppPaths.diagDir(root);
    expect(diag, '${fakeApp.path}\\cache\\diag');
    final probe = File('$diag${Platform.pathSeparator}probe.txt')
      ..writeAsStringSync('ok');
    expect(probe.existsSync(), isTrue);
  }, skip: !Platform.isWindows);

  test('旧版 %APPDATA%\\YuChuan 的数据会搬到便携目录', () {
    // 造一份「旧版数据」：聊天记录 + 联系人 + 一个不该被搬的 instance.json
    final legacy = Directory('${fakeApp.path}\\legacy');
    File('${legacy.path}\\contacts.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[]');
    File('${legacy.path}\\chat\\messages\\a.jsonl')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    File('${legacy.path}\\instance.json').writeAsStringSync('{"pid":1}');

    final moved = AppPaths.migrateFromForTest(legacy.path);
    expect(moved, isTrue);

    final root = AppPaths.windowsRoot()!;
    expect(File('$root\\contacts.json').existsSync(), isTrue);
    expect(File('$root\\chat\\messages\\a.jsonl').existsSync(), isTrue);
    expect(File('$root\\instance.json').existsSync(), isFalse,
        reason: 'instance.json 是运行时握手状态，搬过去只会指向已死的 pid');
  }, skip: !Platform.isWindows);

  test('便携目录已有用户数据时不覆盖（不搬旧版）', () {
    final root = AppPaths.windowsRoot()!;
    File('$root\\contacts.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[{"name":"新数据"}]');

    final legacy = Directory('${fakeApp.path}\\legacy');
    File('${legacy.path}\\contacts.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[{"name":"旧数据"}]');

    final moved = AppPaths.migrateFromForTest(legacy.path);
    expect(moved, isFalse);
    expect(File('$root\\contacts.json').readAsStringSync(), contains('新数据'));
  }, skip: !Platform.isWindows);
}

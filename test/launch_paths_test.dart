import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/services/launch_paths.dart';

/// 启动参数与文件夹展开。
///
/// 反例（真实 bug）：过滤条件只认 `File(a).existsSync()`，文件夹返回 false，
/// 于是 `雨传.exe D:\某个文件夹` 被当成「没有参数」→ 非主实例走
/// 「用户就是想多开」分支 → 又弹一个窗口。
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('launch_paths');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('文件夹必须被认成待发送项（否则会弹新窗口）', () {
    final dir = Directory('${tmp.path}${Platform.pathSeparator}myfolder')
      ..createSync();
    final items = LaunchPaths.existingItems([dir.path]);
    expect(items, [dir.path],
        reason: '文件夹的 File.existsSync() 是 false，必须单独判断');
  });

  test('文件和文件夹混在一起都认', () {
    final f = File('${tmp.path}${Platform.pathSeparator}a.txt')
      ..writeAsStringSync('x');
    final d = Directory('${tmp.path}${Platform.pathSeparator}sub')
      ..createSync();
    final items = LaunchPaths.existingItems([f.path, d.path]);
    expect(items.length, 2);
  });

  test('不存在的路径和标志位被跳过', () {
    final items = LaunchPaths.existingItems(
        ['--enable-asserts', '${tmp.path}${Platform.pathSeparator}nope.txt']);
    expect(items, isEmpty);
  });

  test('文件夹展开保留目录结构（用 » 分隔）', () {
    final root = Directory('${tmp.path}${Platform.pathSeparator}proj');
    Directory('${root.path}${Platform.pathSeparator}sub').createSync(recursive: true);
    File('${root.path}${Platform.pathSeparator}top.txt').writeAsStringSync('1');
    File('${root.path}${Platform.pathSeparator}sub${Platform.pathSeparator}deep.txt')
        .writeAsStringSync('2');

    final out = LaunchPaths.expand([root.path]);
    expect(out.length, 2, reason: '两个文件都要展开出来');
    final names = out.map((e) => e.nameOverride).toSet();
    expect(names.contains('proj»top.txt'), isTrue);
    expect(names.contains('proj»sub»deep.txt'), isTrue,
        reason: '子目录必须保留，接收端靠 » 还原结构');
  });

  test('普通文件的 nameOverride 为 null（用原名）', () {
    final f = File('${tmp.path}${Platform.pathSeparator}plain.txt')
      ..writeAsStringSync('x');
    final out = LaunchPaths.expand([f.path]);
    expect(out.single.path, f.path);
    expect(out.single.nameOverride, isNull);
  });

  test('空文件夹展开为空（不产生任何发送）', () {
    final d = Directory('${tmp.path}${Platform.pathSeparator}empty')
      ..createSync();
    expect(LaunchPaths.expand([d.path]), isEmpty);
  });
}

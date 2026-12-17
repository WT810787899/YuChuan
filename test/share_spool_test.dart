import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/services/share_spool.dart';

/// 磁盘发送清单：兄弟实例写、主实例读。
///
/// 这套机制存在的唯一目的：**文件绝不能因为主实例此刻的状态而丢失**。
/// 所以下面每条都对着一个真实的丢文件场景。
void main() {
  late Directory tmp;
  late File spool;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('spool_test');
    spool = File('${tmp.path}${Platform.pathSeparator}share_spool.txt');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('多个兄弟实例依次追加 → 全部读到', () {
    // Shell 为每个文件拉一个进程，各自写一行
    expect(ShareSpool.append(['a.txt'], file: spool), isTrue);
    expect(ShareSpool.append(['b.txt'], file: spool), isTrue);
    expect(ShareSpool.append(['c.txt'], file: spool), isTrue);
    expect(ShareSpool.takeAll(file: spool), ['a.txt', 'b.txt', 'c.txt']);
  });

  test('takeAll 之后清单为空（不会重复发送）', () {
    ShareSpool.append(['a.txt', 'b.txt'], file: spool);
    expect(ShareSpool.takeAll(file: spool), ['a.txt', 'b.txt']);
    expect(ShareSpool.takeAll(file: spool), isEmpty);
    expect(ShareSpool.pendingCount(file: spool), 0);
  });

  test('重试追加产生重复行时去重（不会发两遍）', () {
    ShareSpool.append(['a.txt'], file: spool);
    ShareSpool.append(['a.txt'], file: spool);
    expect(ShareSpool.takeAll(file: spool), ['a.txt']);
  });

  test('取走期间新追加的文件不丢（rename 而不是读+截断）', () {
    ShareSpool.append(['first.txt'], file: spool);
    final taken = ShareSpool.takeAll(file: spool);
    expect(taken, ['first.txt']);
    // 模拟「取走的同时兄弟进程又写了一个」
    ShareSpool.append(['second.txt'], file: spool);
    expect(ShareSpool.takeAll(file: spool), ['second.txt'],
        reason: '新写入必须落进新清单，不能被上一次取走一起抹掉');
  });

  test('pendingCount 只看不取（面板实时计数）', () {
    ShareSpool.append(['a.txt', 'b.txt'], file: spool);
    expect(ShareSpool.pendingCount(file: spool), 2);
    expect(ShareSpool.pendingCount(file: spool), 2, reason: '不能消耗清单');
    expect(ShareSpool.takeAll(file: spool).length, 2);
  });

  test('空清单 / 不存在的文件都是安全空结果', () {
    expect(ShareSpool.takeAll(file: spool), isEmpty);
    expect(ShareSpool.pendingCount(file: spool), 0);
    ShareSpool.clear(file: spool); // 不存在也不该抛
  });

  test('含换行的路径被跳过（否则一行一个的格式会坏）', () {
    expect(ShareSpool.append(['bad\nname.txt'], file: spool), isFalse);
    expect(ShareSpool.takeAll(file: spool), isEmpty);
  });

  test('clear 之后清单为空', () {
    ShareSpool.append(['a.txt'], file: spool);
    ShareSpool.clear(file: spool);
    expect(ShareSpool.takeAll(file: spool), isEmpty);
  });
}

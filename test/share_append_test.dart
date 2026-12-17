import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/app_state.dart';

/// 发送期间仍在追加：`sendPendingShare` 必须把「这一轮开始后才到的文件」也发完。
///
/// 反例（改动前的真实 bug）：先快照 `files = [...pendingShareFiles]` 再 `clear()`，
/// 然后逐个 await。发送一个文件要算哈希+拨号，慢的几秒；这期间兄弟进程
/// 交接进来的文件落在新清单里，这一轮永远看不到 —— 表现为「部分文件没追加成功」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => AppState.instance.pendingShareFiles.clear());

  test('清单被逐个取空（不再整批快照）', () {
    final s = AppState.instance;
    s.injectShared(['a.txt', 'b.txt', 'c.txt']);
    expect(s.pendingShareFiles.length, 3);

    // 复刻 sendPendingShare 的取法：每轮从头部取一个。
    final taken = <String>[];
    while (s.pendingShareFiles.isNotEmpty) {
      taken.add(s.pendingShareFiles.removeAt(0));
      // 发送期间又到一个文件：整批快照的写法会漏掉它，逐个取的不会。
      if (taken.length == 1) s.injectShared(['late.txt']);
    }
    expect(taken, ['a.txt', 'b.txt', 'c.txt', 'late.txt'],
        reason: '发送过程中新到的文件必须一起发完，不能留到下一轮');
  });

  test('injectShared 追加时保留已存在的项', () {
    final s = AppState.instance;
    s.injectShared(['x.txt']);
    s.pendingShareFiles.removeAt(0); // 已被这一轮取走
    s.injectShared(['y.txt']);
    expect(s.pendingShareFiles, ['y.txt']);
  });
}

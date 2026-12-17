import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/services/single_instance_lock.dart';

/// 主实例判定：**右键发送完全没反应**的根因就在这里。
///
/// 反例：以前用 `GetLastError() == ERROR_ALREADY_EXISTS` 判「已有主实例」。
/// GetLastError 是线程级的，跨 FFI 边界会被 Dart 运行时内部的 Win32 调用
/// 覆盖 —— 读到的是别处残值。残值一旦恰好是 183，这个进程就误判成
/// 「已有主实例」，写个 share_spool.txt 就 exit(0)：窗口不开、面板不弹，
/// 用户点了右键发送什么反应都没有。
///
/// 现在改用 WaitForSingleObject 问内核「这个互斥体现有没有人持有」，
/// 不读任何全局错误码。判定逻辑抽成纯函数，这里直接钉住。
void main() {
  test('WAIT_OBJECT_0 → 我是主实例', () {
    expect(SingleInstanceLock.isOwnerFromWaitResult(0), isTrue);
  });

  test('WAIT_ABANDONED → 前持有者崩了，所有权转给我，仍是主实例', () {
    // 0x80：上个实例被杀掉，互斥体被遗弃。不能因此谁都不当主实例，
    // 否则崩溃一次之后，每次右键发送都石沉大海。
    expect(SingleInstanceLock.isOwnerFromWaitResult(0x80), isTrue);
  });

  test('WAIT_TIMEOUT → 别人持有，不是主实例', () {
    expect(SingleInstanceLock.isOwnerFromWaitResult(0x102), isFalse);
  });

  test('其他返回码一律当非主实例（宁可多开一个窗口，不要静默吞掉文件）', () {
    for (final rc in [1, 0xFFFFFFFF, 0x102 + 1]) {
      expect(SingleInstanceLock.isOwnerFromWaitResult(rc), isFalse,
          reason: 'rc=$rc 无法判定，走非主实例分支');
    }
  });

  test('常量与 Win32 一致', () {
    expect(SingleInstanceLock.waitObject0, 0x00000000);
    expect(SingleInstanceLock.waitAbandoned, 0x00000080);
    expect(SingleInstanceLock.waitTimeout, 0x00000102);
  });
}

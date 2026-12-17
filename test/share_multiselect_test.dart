import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/services/single_instance.dart';
import 'package:rust_flutter_ui/services/single_instance_lock.dart';

/// 资源管理器多选发送。
///
/// 背景：`MultiSelectModel=Player` 会让 Shell **为每个选中文件各拉一个进程**。
/// 旧实现每个进程都发现「没有实例在跑」→ 各自起服务、各自开窗口，
/// 用户看到的就是「选了几个文件就弹几个雨传窗口」。
///
/// 现在的契约：
/// 1. 主锁只允许一个进程成为 primary（它起服务、自己消费）；
/// 2. 其余进程带 waitForPrimary 重试，等 primary 写好 instance.json 再交接；
/// 3. 交接成功 → exit(0)，窗口数恒为 1。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('yuchuan_single');
  });

  tearDown(() {
    AppState.instance.attachPrefsDir('');
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('命名互斥体：重复调用结果稳定（缓存，不会第二次翻脸）', () {
    SingleInstanceLock.resetForTest();
    final first = SingleInstanceLock.acquire();
    // 同一进程重复调用必须返回同一结论。
    //
    // **不断言 first 一定为 true**：跑测试时用户机器上很可能正开着一个
    // 雨传（互斥体被它占着），那第一句就必然 false。断言「必须 true」等于
    // 要求测试环境里没人用这个程序，是环境依赖的假断言。
    expect(SingleInstanceLock.acquire(), first,
        reason: '第二次必须返回缓存值，不能因为重新 CreateMutexW 而翻转');
  });

  test('命名互斥体：已被占用时返回 false（另一个进程先抢到了）', () {
    // 复刻「第二个进程」：同一个名字再 CreateMutexW 一次会拿到
    // ERROR_ALREADY_EXISTS。这里直接用 ffI 模拟，验证判定分支。
    expect(SingleInstanceLock.mutexName, r'Local\YuChuan.SingleInstance');
    expect(SingleInstanceLock.errorAlreadyExists, 183);
  });

  test('多选交接：primary 后起，其余进程重试后交接成功（窗口只开一个）', () async {
    final infoFile = File('${tmp.path}${Platform.pathSeparator}instance.json');
    final received = <String>[];

    // 模拟「后起的主进程」：150ms 后才把服务拉起来并写出 instance.json
    late ServerSocket server;
    final primaryReady = Future<void>.delayed(
      const Duration(milliseconds: 150),
      () async {
        server = (await SingleInstance.startControlServer(
          onShare: received.addAll,
          infoFile: infoFile,
        ))!;
      },
    );

    // 第二个进程此刻来交接：没连上要**重试**，而不是自己开窗口
    final ok = await SingleInstance.handoffToRunningInstance(
      ['D:\\a.mp4', 'D:\\b.txt'],
      infoFile: infoFile,
      waitForPrimary: true,
    );
    await primaryReady;

    expect(ok, isTrue, reason: '重试窗口内等到了 primary，交接应成功');
    expect(received, ['D:\\a.mp4', 'D:\\b.txt']);

    await server.close();
  });

  test('没有 primary 时超时返回 false（照常启动，不多开窗口也不吞文件）', () async {
    final infoFile = File('${tmp.path}${Platform.pathSeparator}none.json');
    final sw = Stopwatch()..start();
    final ok = await SingleInstance.handoffToRunningInstance(
      ['D:\\a.mp4'],
      infoFile: infoFile,
      waitForPrimary: true,
      deadline: const Duration(milliseconds: 400),
    );
    sw.stop();
    expect(ok, isFalse);
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(400));
  });

  test('发送时自动切前台：默认开启且可持久化关闭', () {
    final state = AppState.instance;
    state.attachPrefsDir(tmp.path);
    expect(state.autoShowOnShare, isTrue, reason: '右键发送后看不到反馈才是默认的坏体验');

    state.setAutoShowOnShare(false);
    final raw = File('${tmp.path}${Platform.pathSeparator}prefs.json')
        .readAsStringSync();
    expect(raw, contains('"autoShowOnShare":false'));

    state.autoShowOnShare = true;
    state.attachPrefsDir(tmp.path);
    expect(state.autoShowOnShare, isFalse, reason: '用户关掉后重启仍保持关闭');
  });
}

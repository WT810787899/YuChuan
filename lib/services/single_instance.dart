import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'app_paths.dart';

/// Windows 单实例「尽力交接」：应用已在运行时，右键「通过雨传发送」
/// 拉起的第二个进程把文件清单递给运行中的实例后自己退出；连不上
/// （没在运行/握手失败）就照常启动 —— **不做强制单实例**，多开仍允许。
///
/// 机制（纯 Dart，不动 C++ runner）：
/// - 首个/任一实例启动时在 127.0.0.1 随机端口起 TCP 控制服务，
///   把 {pid, port} 写到 %LOCALAPPDATA%\\yuchuan\\instance.json；
/// - 带文件参数的新进程先读该文件并尝试连接：连上 → 发一行 JSON 清单
///   → 等回 `OK` → AppActivate 唤起目标窗口 → exit(0)；
/// - 任何一步失败 → 返回 false，新进程继续正常启动（自己成为发送方）。
///
/// 过期文件（实例崩溃没清理）会因连接失败被自然忽略；新实例启动后会
/// 覆盖写入自己的 {pid, port}。
class SingleInstance {
  SingleInstance._();

  static File defaultInfoFile() {
    // 便携：与其它数据同目录（`<exe目录>\\cache\\instance.json`），
    // 整个程序文件夹搬走时，这个「谁在跑」的握手文件也跟着走。
    final base = AppPaths.windowsRoot() ??
        Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['TEMP'] ??
        '.';
    return File('$base${Platform.pathSeparator}instance.json');
  }

  /// 排查用落地日志：追加到 `<数据目录>/diag/`（便携版在 exe 旁 cache/diag）。
  /// 原路径 %TEMP%\\yuchuan_handoff_diag.txt。
  /// 交接失败目前全靠静默兜底，线上无从判断卡在哪一步——出问题时看这里。
  static void log(String msg) {
    // 诊断关闭（默认）→ 直接返回，一个字节都不写。
    //
    // `flutter test` 的宿主是 flutter_tester.exe，AppPaths.windowsRoot() 会
    // 返回 null，以前这里的兜底把日志写进 `%APPDATA%\YuChuan\diag` ——
    // 用户在自己机器上跑一次测试，C 盘就多出一个「雨传」目录，看起来像
    // 便携化失效了。诊断日志只对真实运行有意义。
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    final dir = AppPaths.diagDir(AppPaths.windowsRoot());
    if (dir == null) return; // 诊断已关闭：不写、也不换地方写
    try {
      File('$dir${Platform.pathSeparator}yuchuan_handoff_diag.txt').writeAsStringSync(
          '${DateTime.now().toIso8601String()} pid=${_currentPid()} $msg\n',
          mode: FileMode.append);
    } catch (_) {}
  }

  /// 当前进程 pid（Dart 没有 Process.pid，Windows 下走 kernel32；
  /// 拿不到返回 0，客户端会跳过唤起窗口这一步）。
  static int _currentPid() {
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final fn = k32
          .lookupFunction<Uint32 Function(), int Function()>(
              'GetCurrentProcessId');
      return fn();
    } catch (_) {
      return 0;
    }
  }

  /// 起控制服务（任一实例启动时调用）。[onShare] 收到交接来的文件清单。
  /// [infoFile] 默认写 `<数据目录>/instance.json`（便携版在 exe 旁 cache）。
  /// 原路径 %LOCALAPPDATA%\\yuchuan\\instance.json（测试可注入）。
  /// 返回监听中的 ServerSocket（失败返回 null，不影响主流程）。
  static Future<ServerSocket?> startControlServer({
    required void Function(List<String> files) onShare,
    bool writeInfoFile = true,
    File? infoFile,
  }) async {
    try {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      if (writeInfoFile) {
        final f = infoFile ?? defaultInfoFile();
        await f.parent.create(recursive: true);
        await f.writeAsString(
            jsonEncode({'pid': _currentPid(), 'port': server.port}));
      }
      server.listen((socket) {
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          try {
            final msg = jsonDecode(line) as Map<String, dynamic>;
            if (msg['type'] == 'share') {
              final files = (msg['files'] as List<dynamic>? ?? [])
                  .whereType<String>()
                  .toList();
              if (files.isNotEmpty) {
                log('server received share files=$files');
                onShare(files);
              }
            }
            socket.add(utf8.encode('OK\n'));
            socket.flush().whenComplete(() => socket.destroy());
          } catch (e) {
            log('server onMessage error: $e');
            try {
              socket.add(utf8.encode('ERR\n'));
              socket.flush().whenComplete(() => socket.destroy());
            } catch (_) {}
          }
        }, onError: (e) => log('server stream error: $e'),
            onDone: () => socket.destroy());
      });
      log('server listening port=${server.port}');
      return server;
    } catch (e) {
      log('server start FAILED: $e'); // 控制服务起不来不影响主流程
      return null;
    }
  }

  /// 带文件参数的新进程调用：尝试交给运行中的实例。
  /// 返回 true = 交接成功（调用方应 exit(0)）。
  ///
  /// [waitForPrimary] 为 true 时在 [deadline] 内**反复重试**：多选文件右键
  /// 发送会同时拉起多个进程，抢到主锁的那个还在初始化、instance.json 还没
  /// 写出来，其余进程必须等它，否则每个都「没连上」→ 各自开窗口。
  static Future<bool> handoffToRunningInstance(
    List<String> files, {
    File? infoFile,
    bool waitForPrimary = false,
    Duration deadline = const Duration(seconds: 6),
  }) async {
    if (files.isEmpty) {
      log('handoff: no files');
      return false;
    }
    final stopAt = DateTime.now().add(deadline);
    while (true) {
      if (await _handoffOnce(files, infoFile: infoFile)) return true;
      if (!waitForPrimary || DateTime.now().isAfter(stopAt)) return false;
      // 主进程还在起：等它把 instance.json 写出来
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  }

  /// 单次握手。成功即返回 true（调用方应 exit(0)）。
  static Future<bool> _handoffOnce(
    List<String> files, {
    File? infoFile,
  }) async {
    final f = infoFile ?? defaultInfoFile();
    Map<String, dynamic> info;
    try {
      info = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (e) {
      log('handoff: info read fail path=${f.path} ($e)');
      return false; // 没有实例在跑（或文件已损坏）
    }
    final port = info['port'];
    if (port is! int || port <= 0) {
      log('handoff: bad port info=$info');
      return false;
    }
    // **死指针检测**：instance.json 里的进程已经退出了，端口自然连不上。
    //
    // 不查这一下会浪费 500ms 连接超时（Windows 上连一个已关闭的本地端口
    // 常常是 timeout 而不是 refused），更糟的是让调用方以为「实例在跑但
    // 不接活」，于是自己开窗口 —— 用户看到的就是多余窗口。
    final pid = info['pid'];
    if (pid is int && pid > 0 && !_processAlive(pid)) {
      log('handoff: stale instance pid=$pid -> ignore');
      try {
        f.deleteSync();
      } catch (_) {}
      return false;
    }
    Socket? sock;
    try {
      log('handoff: connecting port=$port files=${files.length}');
      sock = await Socket.connect(InternetAddress.loopbackIPv4, port,
          timeout: const Duration(milliseconds: 500));
      sock.add(utf8.encode(
          '${jsonEncode({'type': 'share', 'files': files})}\n'));
      await sock.flush();
      // 等首实例回 OK；拿不到/不是 OK 都当成交接失败，走正常启动
      final ack = await sock
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 2));
      log('handoff: ack=$ack');
      if (ack != 'OK') return false;
      await _activateProcess(info['pid']);
      log('handoff: OK -> exit');
      return true;
    } on TimeoutException catch (e) {
      log('handoff: ack timeout ($e)');
      return false;
    } catch (e) {
      log('handoff: error ($e)');
      return false;
    } finally {
      sock?.destroy();
    }
  }

  /// 进程是否还活着（`OpenProcess` + `GetExitCodeProcess`）。
  ///
  /// 用 ffi 直连 kernel32：`tasklist` 要起一个进程，比连接超时还慢。
  static bool _processAlive(int pid) {
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final openProcess = k32.lookupFunction<
          IntPtr Function(Uint32, Int32, Uint32),
          int Function(int, int, int)>('OpenProcess');
      final getExitCode = k32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint32>),
          int Function(int, Pointer<Uint32>)>('GetExitCodeProcess');
      final closeHandle =
          k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
              'CloseHandle');

      // PROCESS_QUERY_LIMITED_INFORMATION = 0x1000（Vista+ 最省权限的查询权）
      final h = openProcess(0x1000, 0, pid);
      if (h == 0) return false; // 打不开 = 已经没了（或无权，也当没了）
      try {
        final code = callocUint32();
        try {
          if (getExitCode(h, code) == 0) return true; // 查不到就当活着，别误删
          // STILL_ACTIVE = 259
          return code.value == 259;
        } finally {
          freeUint32(code);
        }
      } finally {
        closeHandle(h);
      }
    } catch (_) {
      return true; // 判断不了就当活着：宁可多试一次交接，也别乱开窗口
    }
  }

  static Pointer<Uint32> callocUint32() {
    final p = ole32.lookupFunction<Pointer<Uint32> Function(IntPtr),
        Pointer<Uint32> Function(int)>('CoTaskMemAlloc')(4);
    return p;
  }

  static void freeUint32(Pointer<Uint32> p) {
    ole32.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('CoTaskMemFree')(p.cast());
  }

  static final DynamicLibrary ole32 = DynamicLibrary.open('ole32.dll');

  /// 唤起目标进程的窗口到前台（本进程刚被用户拉起，有抢焦点的资格）。
  /// 用 WScript.Shell.AppActivate(pid)，零依赖；失败不影响交接。
  static Future<void> _activateProcess(Object? pid) async {
    if (pid is! int || pid <= 0) return;
    final pidStr = pid.toString();
    try {
      await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        '(New-Object -ComObject WScript.Shell).AppActivate($pidStr)',
      ]);
    } catch (_) {}
  }
}

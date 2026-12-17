import 'dart:ffi';
import 'dart:io';

/// Windows 命名互斥体单实例锁（`CreateMutexW`）。
///
/// **为什么不用文件锁**：`RandomAccessFile.lockSync` 看似能跨进程互斥，
/// 但它依赖「锁区间非空」和「文件可写」两个隐含前提 —— 空文件上锁等于没锁，
/// 程序目录只读时直接抛异常。两种情况下每个进程都认为自己是主实例，
/// 用户看到的就是「右键发一个文件也弹好几个窗口」。
///
/// 命名互斥体是 Windows 上单实例的标准做法：
/// - 内核对象，跨进程天然互斥；
/// - 进程无论正常退出还是被杀，句柄关闭时自动释放，不会留死锁；
/// - 名字带 `Local\` 前缀 → 只在当前登录会话内互斥（多用户各开一个，符合预期）。
class SingleInstanceLock {
  SingleInstanceLock._();

  /// 名字固定：同一台机器的同一会话里，只允许一个主实例。
  static const String mutexName = r'Local\YuChuan.SingleInstance';

  /// `ERROR_ALREADY_EXISTS`：CreateMutexW 返回的「名字已被占用」错误码。
  ///
  /// **不再用它判定主实例**（见 [acquire] 注释）：GetLastError 跨 FFI 边界
  /// 会被运行时内部调用覆盖，读到残值就会误判。保留常量只为可读性。
  static const int errorAlreadyExists = 183;

  /// `WaitForSingleObject` 返回码。
  static const int waitObject0 = 0x00000000; // 拿到所有权
  static const int waitAbandoned = 0x00000080; // 前持有者崩溃，所有权转给我
  static const int waitTimeout = 0x00000102; // 别人持有 = 已有主实例

  /// 关闭句柄（判定失败时要把刚创建的互斥体关掉，不然泄漏一个内核对象）。
  static void closeHandleFn(int h) {
    try {
      DynamicLibrary.open('kernel32.dll')
          .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
              'CloseHandle')(h);
    } catch (_) {}
  }

  /// 句柄必须留到进程结束（关掉就等于放锁），所以存成 static。
  // ignore: unused_field
  static int _handle = 0;

  /// 已经判断过（无论成败）：重复调用直接返回缓存结果，
  /// 避免第二次 CreateMutexW 把「自己刚创建的」误判成「已存在」。
  static bool? _result;

  /// 抢主实例。true = 本进程是主实例（该开窗口、该起控制服务）。
  static bool acquire() {
    final cached = _result;
    if (cached != null) return cached;
    if (!Platform.isWindows) return _result = false;
    Pointer<Uint16> name = nullptr;
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final createMutex = k32.lookupFunction<
          IntPtr Function(Pointer<Void>, Int32, Pointer<Uint16>),
          int Function(Pointer<Void>, int, Pointer<Uint16>)>('CreateMutexW');

      name = _toUtf16(mutexName);
      // **bInitialOwner 必须为 TRUE（1）。**
      //
      // 传 0 时互斥体创建出来是无主状态，下面 WaitForSingleObject 立刻就能
      // 拿到 WAIT_OBJECT_0 —— 每个进程都以为自己抢到了，全都开窗口。
      // 传 1 时创建者直接持有，第二个进程的 WaitForSingleObject 才会超时。
      final h = createMutex(nullptr, 1, name);
      if (h == 0) return _result = false;

      // **不能用 GetLastError 判定。**
      //
      // 原来写的是 `err == ERROR_ALREADY_EXISTS`，但 GetLastError 在 FFI
      // 调用之间会被 Dart 运行时内部的 Win32 调用覆盖 —— 读到的是别处的
      // 残值。一旦残值恰好是 183，这个进程就误判成「已有主实例」，
      // 写个清单就退出：窗口不开、面板不弹，右键发送**完全没反应**。
      //
      // 改成问内核「这个互斥体现在有没有人持有」：
      //   WAIT_OBJECT_0  (0)   → 无主，我刚拿到所有权 = 我是主实例
      //   WAIT_ABANDONED (128) → 前一个持有者崩溃了，所有权转给我 = 主实例
      //   WAIT_TIMEOUT   (258) → 别人持有 = 已有主实例
      // 这条路径不读任何全局错误码，跨 FFI 边界也稳。
      final waitForSingleObject = k32.lookupFunction<
          Uint32 Function(IntPtr, Uint32),
          int Function(int, int)>('WaitForSingleObject');
      final rc = waitForSingleObject(h, 0); // 0 = 不等待，只看当下
      if (isOwnerFromWaitResult(rc)) {
        _handle = h;
        return _result = true;
      }
      closeHandleFn(h);
      return _result = false;
    } catch (_) {
      // 极少数环境拿不到 kernel32：当作非主实例，让上层走
      // 「等待交接 / 照常启动」的兜底，绝不因此崩掉启动。
      return _result = false;
    } finally {
      if (name != nullptr) _free(name);
    }
  }

  /// `WaitForSingleObject` 返回码 → 我是不是主实例。
  ///
  /// 抽成纯函数是为了能直接测：这是「右键发送完全没反应」的那个判定点，
  /// 之前用 GetLastError 判错，导致每个进程都以为已有主实例、写完清单就退出。
  static bool isOwnerFromWaitResult(int rc) {
    // WAIT_OBJECT_0：互斥体无主，我刚拿到所有权
    // WAIT_ABANDONED：前一个持有者崩溃退出，所有权转给我
    // 两者都是「我是主实例」。WAIT_TIMEOUT（别人持有）才是「已有主实例」。
    return rc == waitObject0 || rc == waitAbandoned;
  }

  /// 把自己翻成主实例。
  ///
  /// 用在「抢锁说非主实例，但清单没人消费」的兜底上：那个判定可能错，
  /// 而错误代价是用户右键发送毫无反应 —— 宁可多开一个窗口自己处理，
  /// 也不能把文件扔进没人读的抽屉。
  static void forcePrimary() {
    _result = true;
  }

  /// 测试用：重置判断结果（句柄不释放，语义上仍是「本进程持有」）。
  static void resetForTest() {
    _result = null;
  }

  /// UTF-16（含结尾 0）写入手动分配的内存。
  ///
  /// 不用 `package:ffi` 的 `toNativeUtf16`：只为一根字符串再引一个依赖不值当。
  /// 分配/释放走 ole32 的 `CoTaskMemAlloc` / `CoTaskMemFree` —— Windows 自带，
  /// 语义就是「谁分配谁释放」的进程堆内存。
  static Pointer<Uint16> _toUtf16(String s) {
    final units = s.codeUnits;
    final bytes = (units.length + 1) * 2;
    final p = _ole32
        .lookupFunction<
            Pointer<Uint16> Function(IntPtr),
            Pointer<Uint16> Function(int)>('CoTaskMemAlloc')(bytes);
    if (p == nullptr) throw StateError('CoTaskMemAlloc failed');
    for (var i = 0; i < units.length; i++) {
      p[i] = units[i];
    }
    p[units.length] = 0;
    return p;
  }

  static void _free(Pointer<Uint16> p) {
    try {
      _ole32.lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('CoTaskMemFree')(p.cast());
    } catch (_) {}
  }

  static final DynamicLibrary _ole32 = DynamicLibrary.open('ole32.dll');
}

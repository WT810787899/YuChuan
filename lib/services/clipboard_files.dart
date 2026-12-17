import 'dart:ffi';
import 'dart:io';

/// 剪贴板里的「文件」清单（Windows CF_HDROP）。
///
/// 为什么需要它：输入框的粘贴入口此前只走 Flutter 的
/// `Clipboard.getData('text/plain')`。资源管理器复制文件时，剪贴板里放的是
/// CF_HDROP（DROPFILES 结构 + UTF-16 路径数组），**没有** CF_UNICODETEXT，
/// 于是 `getData('text/plain')` 返回 null —— 用户看到的就是「外面复制文件、
/// 软件里粘贴没反应」。这里直接读 CF_HDROP。
///
/// 约束：
/// - 先 `IsClipboardFormatAvailable(CF_HDROP)` 判断，没有文件时**不开剪贴板**，
///   避免和别的程序抢锁、也避免无谓的闪一下；
/// - `OpenClipboard` 可能被别的进程占着，最多重试 5 次（每次 10ms）；
/// - 全程 `dart:ffi` 直连 user32/kernel32/shell32，不引入新依赖，
///   与 `services/single_instance.dart` 的做法一致。
class ClipboardFiles {
  ClipboardFiles._();

  /// CF_HDROP：资源管理器「复制/剪切」文件时写入的剪贴板格式。
  static const int _cfHDrop = 15;

  /// 读当前剪贴板里的本地路径（文件或文件夹，顺序与资源管理器一致）。
  /// 没有文件格式、非 Windows、或剪贴板被独占时返回空列表（不抛异常）。
  static Future<List<String>> read() async {
    if (!Platform.isWindows) return const [];
    final win32 = _Win32.instance;
    if (win32 == null) return const [];
    if (win32.isClipboardFormatAvailable(_cfHDrop) == 0) return const [];
    for (var attempt = 0; attempt < 5; attempt++) {
      if (win32.openClipboard(nullptr) != 0) {
        try {
          return win32.readDropFiles(_cfHDrop);
        } finally {
          win32.closeClipboard();
        }
      }
      // 剪贴板被别的进程短暂占用（Office/浏览器偶发），等一下再抢。
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return const [];
  }

  /// 同步判断剪贴板里有没有文件（CF_HDROP）。
  /// 给键盘事件用：`HardwareKeyboard` 的 handler 是同步的，不能 await，
  /// 而 `IsClipboardFormatAvailable` 只查格式位 —— 不开剪贴板、无副作用、
  /// 微秒级，可以放心在每个 Ctrl+V 上调用一次。
  static bool hasFilesSync() {
    if (!Platform.isWindows) return false;
    final win32 = _Win32.instance;
    if (win32 == null) return false;
    return win32.isClipboardFormatAvailable(_cfHDrop) != 0;
  }
}

/// user32 / kernel32 / shell32 的最小绑定（只覆盖读 CF_HDROP 需要的几个）。
class _Win32 {
  _Win32._(this._user32, this._kernel32, this._shell32)
      : _openClipboard = _user32.lookupFunction<Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)>('OpenClipboard'),
        _closeClipboard =
            _user32.lookupFunction<Int32 Function(), int Function()>(
                'CloseClipboard'),
        _isFormatAvailable = _user32
            .lookupFunction<Int32 Function(Uint32), int Function(int)>(
                'IsClipboardFormatAvailable'),
        _getClipboardData = _user32.lookupFunction<
                Pointer<Void> Function(Uint32),
                Pointer<Void> Function(int)>('GetClipboardData'),
        _globalLock = _kernel32.lookupFunction<
                Pointer<Void> Function(Pointer<Void>),
                Pointer<Void> Function(Pointer<Void>)>('GlobalLock'),
        _globalUnlock = _kernel32.lookupFunction<
                Int32 Function(Pointer<Void>),
                int Function(Pointer<Void>)>('GlobalUnlock'),
        _getProcessHeap = _kernel32
            .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
                'GetProcessHeap'),
        _heapAlloc = _kernel32.lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Uint32, IntPtr),
            Pointer<Void> Function(Pointer<Void>, int, int)>('HeapAlloc'),
        _heapFree = _kernel32.lookupFunction<
            Int32 Function(Pointer<Void>, Uint32, Pointer<Void>),
            int Function(Pointer<Void>, int, Pointer<Void>)>('HeapFree'),
        _dragQueryFile = _shell32.lookupFunction<
            Uint32 Function(Pointer<Void>, Uint32, Pointer<Uint16>, Uint32),
            int Function(Pointer<Void>, int, Pointer<Uint16>, int)>(  
            'DragQueryFileW');

  /// 加载失败（非 Windows 或系统 DLL 异常）时返回 null，调用方按「无文件」处理。
  static _Win32? get instance {
    if (_cached != null) return _cached;
    try {
      _cached = _Win32._(
        DynamicLibrary.open('user32.dll'),
        DynamicLibrary.open('kernel32.dll'),
        DynamicLibrary.open('shell32.dll'),
      );
    } catch (_) {
      _cached = null;
    }
    return _cached;
  }

  static _Win32? _cached;

  // 只为了保活 DynamicLibrary 句柄：Dart 侧一旦丢弃引用，底层模块可能被卸载，
  // lookupFunction 出来的函数指针就悬空了。
  // ignore: unused_field
  final DynamicLibrary _user32;
  // ignore: unused_field
  final DynamicLibrary _kernel32;
  // ignore: unused_field
  final DynamicLibrary _shell32;

  final int Function(Pointer<Void>) _openClipboard;
  final int Function() _closeClipboard;
  final int Function(int) _isFormatAvailable;
  final Pointer<Void> Function(int) _getClipboardData;
  final Pointer<Void> Function(Pointer<Void>) _globalLock;
  final int Function(Pointer<Void>) _globalUnlock;
  final Pointer<Void> Function() _getProcessHeap;
  final Pointer<Void> Function(Pointer<Void>, int, int) _heapAlloc;
  final int Function(Pointer<Void>, int, Pointer<Void>) _heapFree;
  final int Function(Pointer<Void>, int, Pointer<Uint16>, int) _dragQueryFile;

  int openClipboard(Pointer<Void> owner) => _openClipboard(owner);

  int closeClipboard() => _closeClipboard();

  int isClipboardFormatAvailable(int format) => _isFormatAvailable(format);

  /// 剪贴板已处于打开状态时调用：解析 CF_HDROP 的路径数组。
  /// `DragQueryFileW(hDrop, 0xFFFFFFFF, null, 0)` 返回条目总数；单个条目
  /// 先问长度再取内容，避免固定 MAX_PATH 把超长路径截断。
  List<String> readDropFiles(int format) {
    final handle = _getClipboardData(format);
    if (handle.address == 0) return const [];
    final drop = _globalLock(handle);
    if (drop.address == 0) return const [];
    try {
      final count = _dragQueryFile(drop, 0xFFFFFFFF, nullptr, 0);
      if (count == 0) return const [];
      final out = <String>[];
      for (var i = 0; i < count; i++) {
        final chars = _dragQueryFile(drop, i, nullptr, 0);
        if (chars == 0) continue;
        // +1 给结尾的 NUL；Windows 的 wchar_t 是 2 字节。
        final buf = _alloc((chars + 1) * 2);
        if (buf.address == 0) break;
        try {
          final wide = buf.cast<Uint16>();
          final written = _dragQueryFile(drop, i, wide, chars + 1);
          if (written == 0) continue;
          out.add(_decodeUtf16(wide, written));
        } finally {
          _free(buf);
        }
      }
      return out;
    } finally {
      _globalUnlock(handle);
    }
  }

  Pointer<Void> _alloc(int bytes) => _heapAlloc(_getProcessHeap(), 0, bytes);

  void _free(Pointer<Void> p) => _heapFree(_getProcessHeap(), 0, p);

  static String _decodeUtf16(Pointer<Uint16> p, int length) {
    final units = <int>[];
    for (var i = 0; i < length; i++) {
      final unit = p[i];
      if (unit == 0) break;
      units.add(unit);
    }
    // Windows 文件名是 UTF-16LE，可能含代理对（emoji/生僻字），
    // 按 code unit 收集后交给 fromCharCodes，不能按字节解。
    return String.fromCharCodes(units);
  }
}

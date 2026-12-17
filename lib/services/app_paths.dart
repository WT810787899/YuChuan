import 'dart:io';

import 'platform_channel.dart';

/// 应用数据根目录（便携版：跟着 exe 走）。
///
/// 规则：
/// - Windows：`<exe 所在目录>\\cache`。整个程序文件夹可以整包拷到 U 盘/另一台
///   机器，聊天记录、联系人、外观设置、收件文件、instance.json 全在里面。
/// - 程序目录不可写（装在 `C:\\Program Files` 且没管理员权限）时，回落
///   `%APPDATA%\\YuChuan` —— 便携的代价不能是「装到 Program Files 就崩」。
/// - Android：应用私有目录（`filesDir`），与便携无关，但共用同一个入口。
///
/// 目录布局（Windows）：
/// ```
/// <exe目录>\\cache\\
///   device_id, contacts.json, appearance.json, prefs.json, removed_peers.json
///   instance.json                 ← 单实例交接的 {pid, port}
///   diag\\                          ← 启动/交接诊断日志
///   chat\\messages\\*.jsonl         ← 聊天记录
///   chat\\downloads\\               ← 收到的文件
/// ```
class AppPaths {
  AppPaths._();

  /// 缓存目录名（放在 exe 旁边，用户一眼能看见）。
  static const String cacheDirName = 'cache';

  static String? _windowsRoot;

  /// 测试钩子：伪造 exe 路径（`flutter test` 的宿主是 SDK 里的
  /// flutter_tester.exe，无法反映「exe 旁 cache」这条真实规则）。
  static String? debugExecutablePath;

  /// 测试钩子：清掉进程内缓存（换过 [debugExecutablePath] 之后必须调）。
  static void resetForTest() => _windowsRoot = null;

  /// Windows 数据根目录（同步，纯字符串运算，进程内缓存）。
  /// 非 Windows 返回 null。
  static String? windowsRoot() {
    final cached = _windowsRoot;
    if (cached != null) return cached;
    if (!Platform.isWindows) return null;
    final portable = _portableRoot();
    if (portable != null) {
      _windowsRoot = portable;
      return portable;
    }
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    final fallback = '$appData${Platform.pathSeparator}YuChuan';
    _windowsRoot = fallback;
    return fallback;
  }

  /// exe 旁的 `cache` 目录；建不出来或写不进去时返回 null（走回落）。
  static String? _portableRoot() {
    try {
      final exe = File(debugExecutablePath ?? Platform.resolvedExecutable);
      // `flutter test` 的宿主是 SDK 里的 flutter_tester.exe：在它旁边建 cache
      // 会把 Flutter SDK 目录弄脏，而且测试本该用 LANCHAT_DATA_DIR 注入临时目录。
      if (exe.uri.pathSegments.last.startsWith('flutter_tester')) return null;
      final exeDir = exe.parent;
      final dir = Directory(
          '${exeDir.path}${Platform.pathSeparator}$cacheDirName');
      dir.createSync(recursive: true);
      // 真写一次才算数：Program Files 下 createSync 可能成功而写入被拒。
      //
      // **探针文件名必须唯一（含 pid）。**
      //
      // 以前用固定的 `.writable`：资源管理器多选文件时 Shell 会同时拉起
      // N 个进程，它们在同一瞬间抢同一个探针文件 —— 一个在写、另一个在删，
      // 抛异常就让 `_portableRoot()` 返回 null，那个进程回落到
      // `%APPDATA%\YuChuan`。结果同一批进程分裂到两个数据目录：
      // 兄弟进程把 share_spool.txt 写在 C 盘，主实例在 exe 旁读 D 盘，
      // 清单永远对不上 —— 用户看到的就是「露文件」。
      final probe = File(
          '${dir.path}${Platform.pathSeparator}.writable.$pid');
      try {
        probe.writeAsStringSync('ok', flush: true);
      } finally {
        // 删除失败不算「不可写」：别的进程同时也在清理自己的探针，
        // 这里抛出去会误判成只读目录。
        try {
          probe.deleteSync();
        } catch (_) {}
      }
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  /// 诊断日志总开关。**默认关闭。**
  ///
  /// 打开时会往 `<数据目录>\diag` 写三类文件：交接握手日志、启动诊断、
  /// UI 异常栈。它们只在开发期排查用，正式使用纯属往用户盘上堆垃圾 ——
  /// 交接日志一次多选发送就写几百行，长期跑能到几百 KB。
  ///
  /// 需要排查时把它设成 true 再跑即可（或临时改这一行）。
  static bool diagnosticsEnabled = false;

  /// 诊断日志目录（`<数据目录>\diag`）。
  ///
  /// 返回 null = **诊断已关闭**，调用方必须直接放弃写入，不要退回 %TEMP%。
  /// 以前这里在拿不到目录时回落到 TEMP，结果「关掉诊断」只关掉了位置、
  /// 没关掉行为 —— 日志换个盘继续写。
  static String? diagDir(String? root) {
    if (!diagnosticsEnabled) return null;
    if (root == null || root.isEmpty) return null;
    final dir = Directory('$root${Platform.pathSeparator}diag');
    try {
      dir.createSync(recursive: true);
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  /// 跨平台解析（Android 需要异步拿 filesDir）。
  static Future<String?> resolve() async {
    if (Platform.isAndroid) {
      final base = await YuChuanPlatform.filesDir();
      if (base != null && base.isNotEmpty) return base;
      return null;
    }
    return windowsRoot();
  }

  /// 便携迁移：新版第一次运行时，把旧版 `%APPDATA%\\YuChuan` 整体搬到
  /// `<exe目录>\\cache`，用户升级后聊天记录/联系人不会凭空消失。
  ///
  /// 只在**目标为空**时搬（不覆盖已有数据）；搬完不删旧目录 ——
  /// 万一新位置出问题，用户还能从旧目录捞回记录。返回是否发生了迁移。
  static bool migrateLegacyIfNeeded() {
    if (!Platform.isWindows) return false;
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return false;
    return migrateFromForTest('$appData${Platform.pathSeparator}YuChuan');
  }

  /// 迁移主体（可注入旧目录，测试用）。
  static bool migrateFromForTest(String legacyPath) {
    final root = windowsRoot();
    if (root == null) return false;
    final legacy = Directory(legacyPath);
    if (!legacy.existsSync()) return false;
    // 同一个目录（回落场景）不需要搬。
    if (legacy.path.toLowerCase() == root.toLowerCase()) return false;
    final target = Directory(root);
    try {
      final existing = target.listSync();
      // instance.json / diag 是本机运行态，不算用户数据，不阻止迁移。
      final userData = existing.where((e) {
        final name = e.path
            .split(Platform.pathSeparator)
            .where((s) => s.isNotEmpty)
            .last
            .toLowerCase();
        return name != 'instance.json' && name != 'diag';
      });
      if (userData.isNotEmpty) return false;
      _copyDir(legacy, target);
      return true;
    } catch (_) {
      return false;
    }
  }

  static void _copyDir(Directory from, Directory to) {
    to.createSync(recursive: true);
    for (final entity in from.listSync(recursive: false)) {
      final name = entity.path.split(Platform.pathSeparator).last;
      final dest = '${to.path}${Platform.pathSeparator}$name';
      if (entity is Directory) {
        _copyDir(entity, Directory(dest));
      } else if (entity is File) {
        // instance.json 是「哪个进程在跑」的运行时状态，搬过去只会指向
        // 一个已死的 pid，反而让右键交接白等 2 秒。
        if (name.toLowerCase() == 'instance.json') continue;
        entity.copySync(dest);
      }
    }
  }
}

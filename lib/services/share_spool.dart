import 'dart:io';

import 'app_paths.dart';

/// 发送清单（磁盘上的待发送文件队列）。
///
/// **为什么要有它**：资源管理器多选文件右键发送时，Shell 为每个文件各拉起
/// 一个进程（`MultiSelectModel=Player` 的语义）。这些进程除了抢到主实例的
/// 那一个，其余都必须把文件交给主实例然后退出。
///
/// 以前这一步走的是「TCP 交接 + 内存里的 pendingShareFiles」，问题是：
/// 主实例什么时候在跑、有没有 UI 就绪、面板开没开，全都会影响交接能不能
/// 落进内存 —— 兄弟进程 `ack=OK` 之后内存里那份清单可能早就被下一轮清掉，
/// 于是「露文件」。
///
/// 现在改成**磁盘清单**：兄弟进程只做一件事 —— 把路径追加进这个文件，
/// 然后退出。主实例什么时候读、读几次、面板开没开，全都不影响数据本身。
/// 谁写谁不管，谁读谁负责，中间没有内存态可丢。
///
/// 文件位置：`<数据目录>/share_spool.txt`，一行一个绝对路径。
/// 便携版就是 `<exe目录>\cache\share_spool.txt`。
class ShareSpool {
  ShareSpool._();

  /// 清单文件（测试可注入）。
  static File defaultFile() {
    final base = AppPaths.windowsRoot() ??
        Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['TEMP'] ??
        '.';
    return File('$base${Platform.pathSeparator}share_spool.txt');
  }

  /// 兄弟实例调用：把文件追加进清单，然后调用方直接 exit(0)。
  ///
  /// 返回是否真的写进去了（写失败时调用方仍应退出 —— 再开一个窗口只会
  /// 更糟）。
  static bool append(List<String> files, {File? file}) {
    if (files.isEmpty) return false;
    final f = file ?? defaultFile();
    // 多进程同时追加：FileMode.append 在 Windows 上是 O_APPEND 语义，
    // 单次小写入是原子的。这里再包一层重试，防止极端抢占时抛异常。
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        f.parent.createSync(recursive: true);
        final buf = StringBuffer();
        for (final p in files) {
          final one = p.trim();
          if (one.isEmpty) continue;
          if (one.contains('\n')) continue; // 一行一个，换行会破坏格式
          buf.writeln(one);
        }
        if (buf.isEmpty) return false;
        final raf = f.openSync(mode: FileMode.append);
        try {
          raf.writeStringSync(buf.toString());
          raf.flushSync();
        } finally {
          raf.closeSync();
        }
        return true;
      } catch (_) {
        // 被别的进程占着：等一下就重试
        sleep(const Duration(milliseconds: 30));
      }
    }
    return false;
  }

  /// 主实例调用：取走清单里现有的全部文件，并清空清单。
  ///
  /// 用「rename 成唯一临时名再读」而不是「读 + 截断」：
  /// 读到一半正好有兄弟进程在追加时，截断会把它的写入一起抹掉。
  /// rename 是原子的，改名之后新来的追加会落进一个全新的空清单，
  /// 两边互不干扰。
  static List<String> takeAll({File? file}) {
    final f = file ?? defaultFile();
    if (!f.existsSync()) return const [];
    File? claimed;
    for (var attempt = 0; attempt < 5; attempt++) {
      final tmp = File(
          '${f.path}.taking.${DateTime.now().microsecondsSinceEpoch}.$pid');
      try {
        f.renameSync(tmp.path);
        claimed = tmp;
        break;
      } catch (_) {
        // 文件被占用 / 已被另一个读方抢走：等一下重试；真没了就返回空
        sleep(const Duration(milliseconds: 30));
        if (!f.existsSync()) return const [];
      }
    }
    if (claimed == null) return const [];
    try {
      final out = <String>[];
      for (final line in claimed.readAsLinesSync()) {
        final p = line.trim();
        if (p.isEmpty) continue;
        if (out.contains(p)) continue; // 重试追加会写重复行
        out.add(p);
      }
      return out;
    } catch (_) {
      return const [];
    } finally {
      try {
        claimed.deleteSync();
      } catch (_) {}
    }
  }

  /// 只看不取：清单里现在有几个文件（选人面板的实时计数用）。
  static int pendingCount({File? file}) {
    final f = file ?? defaultFile();
    try {
      if (!f.existsSync()) return 0;
      return f
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)
          .length;
    } catch (_) {
      return 0;
    }
  }

  /// 清空清单（用户取消 / 已全部发送完）。
  static void clear({File? file}) {
    final f = file ?? defaultFile();
    try {
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}

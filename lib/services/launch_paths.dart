import 'dart:io';

/// 启动参数里的「待发送项」过滤：文件**和文件夹**都算。
///
/// 反例（真实 bug）：过滤条件写成 `File(a).existsSync()`，文件夹的
/// `existsSync()` 是 false，于是 `雨传.exe D:\\某个文件夹` 被当成
/// 「没有文件参数」→ 非主实例走「用户就是想多开」分支 → 又弹一个窗口。
///
/// 放在独立文件里是为了能被单元测试直接调用（main.dart 依赖 Flutter 绑定，
/// 不方便为了测一个过滤条件把整条启动链拉起来）。
class LaunchPaths {
  LaunchPaths._();

  /// 从命令行参数里挑出真实存在的文件与文件夹（绝对路径）。
  static List<String> existingItems(List<String> args) {
    final out = <String>[];
    for (final a in args) {
      // 以 - 开头的是 VM/引擎标志位，不是用户路径
      if (a.startsWith('-')) continue;
      if (a.isEmpty) continue;
      final p = a;
      if (File(p).existsSync() || Directory(p).existsSync()) {
        if (!out.contains(p)) out.add(p);
      }
    }
    return out;
  }

  /// 把一个待发送项展开成实际要传的文件清单。
  ///
  /// 文件夹递归展开，并给每个文件加上「文件夹»子目录»文件名」的
  /// `fileNameOverride`（接收端靠 `»` 还原目录结构）。
  ///
  /// 返回 `(path, nameOverride)`；文件夹里的文件带 override，
  /// 普通文件 override 为 null（用原文件名）。
  static List<({String path, String? nameOverride})> expand(
      List<String> items, {
    String folderSep = '»',
  }) {
    final out = <({String path, String? nameOverride})>[];
    for (final item in items) {
      final dir = Directory(item);
      if (!dir.existsSync()) {
        // 普通文件：原名发送
        if (File(item).existsSync()) {
          out.add((path: item, nameOverride: null));
        }
        continue;
      }
      // 文件夹：递归展开，保留目录结构
      final rootName =
          dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(recursive: true);
      } catch (_) {
        continue; // 没权限/被占用：跳过，不中断整批
      }
      for (final e in entries) {
        if (e is! File) continue;
        final rel = e.path
            .substring(dir.path.length)
            .replaceAll('\\', '/')
            .replaceFirst(RegExp(r'^[/]+'), '');
        final encoded = [rootName, ...rel.split('/')].join(folderSep);
        out.add((path: e.path, nameOverride: encoded));
      }
    }
    return out;
  }
}

import 'package:flutter/material.dart';

// ============================================================
// Domain models (mock data layer — M1+ swaps in Rust-backed data)
// ============================================================

/// 发送方气泡底色（绿色）。链接/状态色都以它为对比基准。
const Color kOutgoingBubble = Color(0xFF10B981);

enum DevicePlatform { windows, android }

enum MessageKind { text, image, file }

enum SendState { sending, sent, delivered, failed }

class LanDevice {
  LanDevice({
    required this.id,
    required this.name,
    required this.ip,
    required this.platform,
    this.online = true,
    this.paired = false,
    this.rttMs = 0,
    this.chatPort = 0,
    this.alias = '',
  });

  /// 用户给该联系人起的备注名；空 = 用设备原名。
  ///
  /// 可变：备注随时可改，不需要重建整个设备对象。
  String alias;

  final String id;
  final String name;
  final String ip;
  final DevicePlatform platform;
  final bool online;
  final bool paired;
  final int rttMs;

  /// 对端 TCP 聊天端口（来自发现阶段的 HELLO；0 = 未知，用默认端口）。
  final int chatPort;

  /// 显示名：备注优先，其次设备原名。
  String get displayName => alias.isNotEmpty ? alias : name;

  Color get avatarColor {
    var h = 0;
    for (final c in id.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.55, 0.48).toColor();
  }

  String get initials {
    final parts = displayName.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return (parts[0][0] + parts[1][0]).toUpperCase();
    }
    return name.characters.take(2).toString().toUpperCase();
  }

  IconData get platformIcon =>
      platform == DevicePlatform.windows ? Icons.computer : Icons.phone_android;
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.fromMe,
    required this.kind,
    required this.time,
    this.text = '',
    this.fileName = '',
    this.fileSize = 0,
    this.state = SendState.delivered,
    this.progress = 0,
    this.failed = false,
    this.fileId = '',
    this.filePath = '',
    this.cancelled = false,
    this.queued = false,
    this.paused = false,
  });

  final String id;
  final bool fromMe;
  final MessageKind kind;
  final DateTime time;
  final String text;
  final String fileName;
  final int fileSize;

  /// 关联的传输 id（文件消息用于更新进度；文本消息为空）。
  final String fileId;

  /// 本地文件路径：出站=源文件（重发用），入站=收件目录落盘路径（图片显示用）。
  String filePath;
  SendState state;
  double progress;
  bool failed;

  /// 用户主动取消过（取消的文件不参与自动补发，也不会显示失败样式）。
  bool cancelled;

  /// 离线排队：对方不在线时先存着，等连上后自动补发（只补一次）。
  bool queued;

  /// 发送中被暂停（纯发送侧：停产出 chunk，连接不断）。
  bool paused;
}

class Conversation {
  Conversation({
    required this.device,
    required this.messages,
    this.unread = 0,
    this.draft = '',
    this.lastTsMs = 0,
  });

  final LanDevice device;
  final List<ChatMessage> messages;
  int unread;
  String draft;

  /// 最后一条消息时间（毫秒；来自消息存储摘要，列表排序用）。
  int lastTsMs;

  ChatMessage? get last => messages.isEmpty ? null : messages.last;
}

/// Deterministic gradient used to fake image thumbnails in the demo build.
Gradient thumbnailGradient(String seed) {
  var h = 0;
  for (final c in seed.codeUnits) {
    h = (h * 33 + c) & 0x7fffffff;
  }
  final a = HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.6, 0.55).toColor();
  final b =
      HSLColor.fromAHSL(1, ((h ~/ 7) % 360).toDouble(), 0.65, 0.42).toColor();
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [a, b],
  );
}

String formatBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1024 * 1024 * 1024) {
    return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String relativeTime(DateTime t) {
  final now = DateTime.now();
  final d = now.difference(t);
  if (d.inMinutes < 1) return '刚刚';
  if (d.inMinutes < 60) return '${d.inMinutes}分钟前';
  final today = DateTime(now.year, now.month, now.day);
  if (t.isAfter(today)) return '${d.inHours}小时前';
  if (t.isAfter(today.subtract(const Duration(days: 1)))) return '昨天';
  return '${t.month}-${t.day.toString().padLeft(2, '0')}';
}

String clockTime(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String fileExt(String name) {
  final i = name.lastIndexOf('.');
  return i < 0 ? '' : name.substring(i + 1).toLowerCase();
}

/// 文件大类。
///
/// 气泡卡片按**大类**决定图标与配色（用户要求：音频 / 文档 / 程序要有
/// 自己的卡片图标，不能统统落到「通用文件」那一张）。扩展名 → 大类的映射
/// 集中在 [_extKind]，新增一种后缀只改表，不改两处 switch。
enum FileKind {
  image,
  video,
  audio,
  document,
  sheet,
  slide,
  archive,
  program,
  other,
}

/// 扩展名（小写，不含点）→ 大类。
///
/// 只收录「认得出就必须给专属图标」的后缀；认不出的一律 [FileKind.other]，
/// 走通用文件图标 —— 宁可保守，也不要给 .dat 编一个语义。
const Map<String, FileKind> _extKind = <String, FileKind>{
  // ---- 图片 ----
  'png': FileKind.image,
  'jpg': FileKind.image,
  'jpeg': FileKind.image,
  'gif': FileKind.image,
  'webp': FileKind.image,
  'bmp': FileKind.image,
  'heic': FileKind.image,
  'svg': FileKind.image,
  // ---- 视频 ----
  'mp4': FileKind.video,
  'mkv': FileKind.video,
  'mov': FileKind.video,
  'avi': FileKind.video,
  'webm': FileKind.video,
  'flv': FileKind.video,
  'wmv': FileKind.video,
  'm4v': FileKind.video,
  'mpeg': FileKind.video,
  'mpg': FileKind.video,
  // ---- 音频（本轮新增专属图标）----
  'mp3': FileKind.audio,
  'wav': FileKind.audio,
  'flac': FileKind.audio,
  'aac': FileKind.audio,
  'm4a': FileKind.audio,
  'ogg': FileKind.audio,
  'oga': FileKind.audio,
  'opus': FileKind.audio,
  'wma': FileKind.audio,
  'ape': FileKind.audio,
  'amr': FileKind.audio,
  'aiff': FileKind.audio,
  'mid': FileKind.audio,
  'midi': FileKind.audio,
  // ---- 文档（本轮新增专属图标）----
  'pdf': FileKind.document,
  'doc': FileKind.document,
  'docx': FileKind.document,
  'txt': FileKind.document,
  'md': FileKind.document,
  'markdown': FileKind.document,
  'rtf': FileKind.document,
  'odt': FileKind.document,
  'pages': FileKind.document,
  'tex': FileKind.document,
  'epub': FileKind.document,
  'mobi': FileKind.document,
  'log': FileKind.document,
  // ---- 表格 / 幻灯片 ----
  'xls': FileKind.sheet,
  'xlsx': FileKind.sheet,
  'csv': FileKind.sheet,
  'ods': FileKind.sheet,
  'numbers': FileKind.sheet,
  'ppt': FileKind.slide,
  'pptx': FileKind.slide,
  'key': FileKind.slide,
  'odp': FileKind.slide,
  // ---- 压缩包 / 镜像 ----
  'zip': FileKind.archive,
  'rar': FileKind.archive,
  '7z': FileKind.archive,
  'tar': FileKind.archive,
  'gz': FileKind.archive,
  'tgz': FileKind.archive,
  'bz2': FileKind.archive,
  'xz': FileKind.archive,
  'iso': FileKind.archive,
  // ---- 程序（本轮新增专属图标：可执行文件 / 安装包 / 脚本 / 源码）----
  'apk': FileKind.program,
  'ipa': FileKind.program,
  'exe': FileKind.program,
  'msi': FileKind.program,
  'msix': FileKind.program,
  'bat': FileKind.program,
  'cmd': FileKind.program,
  'com': FileKind.program,
  'scr': FileKind.program,
  'ps1': FileKind.program,
  'sh': FileKind.program,
  'zsh': FileKind.program,
  'vbs': FileKind.program,
  'dll': FileKind.program,
  'so': FileKind.program,
  'dylib': FileKind.program,
  'jar': FileKind.program,
  'war': FileKind.program,
  'deb': FileKind.program,
  'rpm': FileKind.program,
  'pkg': FileKind.program,
  'dmg': FileKind.program,
  'app': FileKind.program,
  'bin': FileKind.program,
  'py': FileKind.program,
  'rb': FileKind.program,
  'pl': FileKind.program,
  'js': FileKind.program,
  'ts': FileKind.program,
  'go': FileKind.program,
  'rs': FileKind.program,
  'c': FileKind.program,
  'h': FileKind.program,
  'cpp': FileKind.program,
  'hpp': FileKind.program,
  'cs': FileKind.program,
  'java': FileKind.program,
  'kt': FileKind.program,
  'swift': FileKind.program,
  'dart': FileKind.program,
};

/// 扩展名 → 大类（大小写不敏感；无后缀 / 认不出 = [FileKind.other]）。
FileKind fileKindOf(String ext) =>
    _extKind[ext.trim().toLowerCase()] ?? FileKind.other;

/// 类型色。
///
/// 同一大类共用一种色：卡片上「图标 + 图标底片 + 边框」三处都取它，
/// 色一散整张卡片就花了。少数后缀有自己的品牌色（pdf 红、apk 安卓青）。
Color extColor(String ext) {
  final e = ext.trim().toLowerCase();
  switch (e) {
    case 'pdf':
      return const Color(0xFFEF4444);
    case 'apk':
      return const Color(0xFF14B8A6);
  }
  switch (fileKindOf(e)) {
    case FileKind.image:
      return const Color(0xFF10B981);
    case FileKind.video:
      return const Color(0xFF8B5CF6);
    case FileKind.audio:
      return const Color(0xFFF97316);
    case FileKind.document:
      return const Color(0xFF3B82F6);
    case FileKind.sheet:
      return const Color(0xFF16A34A);
    case FileKind.slide:
      return const Color(0xFFEA580C);
    case FileKind.archive:
      return const Color(0xFFF59E0B);
    case FileKind.program:
      return const Color(0xFF0EA5E9);
    case FileKind.other:
      return const Color(0xFF64748B);
  }
}

/// 类型图标：一张卡片最先被眼睛读到的东西。
IconData extIcon(String ext) {
  final e = ext.trim().toLowerCase();
  switch (e) {
    case 'pdf':
      return Icons.picture_as_pdf;
    case 'apk':
      return Icons.android;
  }
  switch (fileKindOf(e)) {
    case FileKind.image:
      return Icons.image;
    case FileKind.video:
      return Icons.movie;
    case FileKind.audio:
      return Icons.audiotrack;
    case FileKind.document:
      return Icons.description;
    case FileKind.sheet:
      return Icons.table_chart;
    case FileKind.slide:
      return Icons.slideshow;
    case FileKind.archive:
      return Icons.folder_zip;
    case FileKind.program:
      return Icons.terminal;
    case FileKind.other:
      return Icons.insert_drive_file;
  }
}

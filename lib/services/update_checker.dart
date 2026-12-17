import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'platform_channel.dart';

/// 应用版本号（与 pubspec.yaml 的 version 保持一致，去掉 +build 后缀）。
///
/// 不引入 package_info_plus：多一个原生插件只为读一个字符串不划算，
/// 而且打包脚本也要读同一个值，单一来源更好核对。
/// 改版本时**必须同步** pubspec.yaml —— 见 test/update_check_test.dart。
const String kAppVersion = '1.1.0';

/// GitHub Release 的查询地址（发布脚本用同一个仓库）。
const String kReleaseApiUrl =
    'https://api.github.com/repos/WT810787899/YuChuan/releases/latest';

/// 一次检查更新的结果。
class UpdateInfo {
  const UpdateInfo({
    required this.latestVersion,
    required this.currentVersion,
    required this.notes,
    required this.downloadUrl,
    required this.pageUrl,
  });

  /// 远端最新版本（已去掉前缀 v）。
  final String latestVersion;

  /// 当前运行版本。
  final String currentVersion;

  /// Release 正文（更新日志）。
  final String notes;

  /// 与当前平台匹配的安装包下载地址；找不到时为空串。
  final String downloadUrl;

  /// Release 页面地址（没有匹配的安装包时让用户自己挑）。
  final String pageUrl;

  bool get hasUpdate => compareVersion(latestVersion, currentVersion) > 0;
}

/// 版本比较：按 `.` 切成数字段逐段比，缺的段当 0。
///
/// 返回 >0 表示 a 更新，<0 表示 a 更旧，0 表示相同。
/// 非数字段（如 `1.1.0-beta`）只取前面的数字部分，够用且不会抛异常。
int compareVersion(String a, String b) {
  final pa = _segments(a);
  final pb = _segments(b);
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

List<int> _segments(String v) {
  final cleaned = v.trim().replaceFirst(RegExp(r'^[vV]'), '');
  return [
    for (final part in cleaned.split('.'))
      int.tryParse(RegExp(r'^\d+').stringMatch(part) ?? '') ?? 0,
  ];
}

/// 检查更新（默认关闭，只有用户显式开启后才会被调用）。
///
/// 设计约束：
/// - 只读 GitHub 公开接口，不发送任何本机信息（无埋点、无设备 id）；
/// - 10 秒超时，失败静默返回 null —— 检查更新绝不能拖慢启动或弹错误；
/// - 平台匹配安装包：Windows 找 `windows` 字样的 zip，Android 找 `.apk`。
class UpdateChecker {
  UpdateChecker._();

  static const Duration _timeout = Duration(seconds: 10);

  /// 查询最新 Release；失败（断网 / 404 / 限流）返回 null。
  static Future<UpdateInfo?> check({
    String currentVersion = kAppVersion,
    String apiUrl = kReleaseApiUrl,
    HttpClient? client,
  }) async {
    final http = client ?? HttpClient();
    http.connectionTimeout = _timeout;
    try {
      final req = await http.getUrl(Uri.parse(apiUrl)).timeout(_timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'YuChuan-update-check');
      final res = await req.close().timeout(_timeout);
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join().timeout(_timeout);
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;
      return parseRelease(json, currentVersion: currentVersion);
    } catch (_) {
      // 断网 / 超时 / JSON 损坏：一律当作「没有更新」，不打扰用户
      return null;
    } finally {
      if (client == null) http.close(force: true);
    }
  }

  /// 解析 GitHub Release JSON（抽出来便于测试，不依赖网络）。
  static UpdateInfo? parseRelease(
    Map<String, dynamic> json, {
    String currentVersion = kAppVersion,
  }) {
    final tag = (json['tag_name'] as String? ?? '').trim();
    if (tag.isEmpty) return null;
    final latest = tag.replaceFirst(RegExp(r'^[vV]'), '');

    final assets = (json['assets'] as List?) ?? const [];
    var download = '';
    for (final raw in assets) {
      if (raw is! Map) continue;
      final name = (raw['name'] as String? ?? '').toLowerCase();
      final url = raw['browser_download_url'] as String? ?? '';
      if (url.isEmpty) continue;
      final match = Platform.isWindows
          ? (name.endsWith('.zip') && name.contains('windows'))
          : name.endsWith('.apk');
      if (match) {
        download = url;
        break;
      }
    }

    return UpdateInfo(
      latestVersion: latest,
      currentVersion: currentVersion,
      notes: (json['body'] as String? ?? '').trim(),
      downloadUrl: download,
      pageUrl: json['html_url'] as String? ?? '',
    );
  }

  /// 打开下载地址（没有匹配安装包时退回 Release 页面）。
  static Future<void> openDownload(UpdateInfo info) async {
    final url = info.downloadUrl.isNotEmpty ? info.downloadUrl : info.pageUrl;
    if (url.isEmpty) return;
    await YuChuanPlatform.openUrl(url);
  }
}

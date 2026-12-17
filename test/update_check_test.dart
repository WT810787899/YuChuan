import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/services/update_checker.dart';

/// 检查更新。
///
/// 三条硬约束：
/// 1. **默认关闭** —— 雨传主打「不联网、不经第三方」，主动外连必须用户显式同意；
/// 2. 开关落盘，重启后保持；
/// 3. 版本比较与 Release 解析不依赖网络，可离线验证。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('yuchuan_update');
    AppState.instance.attachPrefsDir(tmp.path);
  });

  tearDown(() {
    AppState.instance.attachPrefsDir('');
    AppState.instance.setCheckUpdatesEnabled(false);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('默认不开启检查更新', () {
    expect(AppState.instance.checkUpdatesEnabled, isFalse,
        reason: '默认外连会直接违背「不经第三方」的产品承诺');
  });

  test('开关可持久化，重启后保持', () {
    final state = AppState.instance;
    state.setCheckUpdatesEnabled(true);
    final raw = File('${tmp.path}${Platform.pathSeparator}prefs.json')
        .readAsStringSync();
    expect(raw, contains('"checkUpdates":true'));

    state.checkUpdatesEnabled = false;
    state.attachPrefsDir(tmp.path);
    expect(state.checkUpdatesEnabled, isTrue);
  });

  test('版本比较按数字段逐段比', () {
    expect(compareVersion('1.1.0', '1.0.0'), greaterThan(0));
    expect(compareVersion('1.0.0', '1.1.0'), lessThan(0));
    expect(compareVersion('1.1.0', '1.1.0'), 0);
    // 段数不同：缺的当 0
    expect(compareVersion('1.2', '1.2.0'), 0);
    expect(compareVersion('1.2.1', '1.2'), greaterThan(0));
    // 前缀 v 与非数字后缀都能吃
    expect(compareVersion('v1.3.0', '1.2.9'), greaterThan(0));
    expect(compareVersion('1.1.0-beta', '1.1.0'), 0);
  });

  test('解析 Release：版本、正文、平台安装包', () {
    final info = UpdateChecker.parseRelease(
      {
        'tag_name': 'v1.2.0',
        'body': '## 新功能\n- 某某',
        'html_url': 'https://github.com/WT810787899/YuChuan/releases/tag/v1.2.0',
        'assets': [
          {
            'name': 'YuChuan-1.2.0-android.apk',
            'browser_download_url': 'https://example.com/a.apk',
          },
          {
            'name': 'YuChuan-1.2.0-windows-portable.zip',
            'browser_download_url': 'https://example.com/w.zip',
          },
        ],
      },
      currentVersion: '1.1.0',
    );

    expect(info, isNotNull);
    expect(info!.latestVersion, '1.2.0');
    expect(info.notes, contains('新功能'));
    expect(info.hasUpdate, isTrue);
    expect(info.downloadUrl,
        Platform.isWindows ? 'https://example.com/w.zip' : 'https://example.com/a.apk');
  });

  test('远端与自己同版本时不算有更新', () {
    final info = UpdateChecker.parseRelease(
      {'tag_name': 'v1.1.0', 'body': '', 'assets': []},
      currentVersion: '1.1.0',
    );
    expect(info, isNotNull);
    expect(info!.hasUpdate, isFalse);
    expect(info.downloadUrl, isEmpty, reason: '没有匹配安装包时退回 Release 页面');
  });

  test('缺少 tag_name 的响应视为无效（不误报更新）', () {
    expect(UpdateChecker.parseRelease({'body': 'x'}), isNull);
    expect(UpdateChecker.parseRelease({'tag_name': ''}), isNull);
  });

  test('kAppVersion 与 pubspec.yaml 保持一致', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version:\s*([0-9.]+)', multiLine: true)
        .firstMatch(pubspec);
    expect(m, isNotNull);
    expect(kAppVersion, m!.group(1),
        reason: '版本号有两个来源，必须同步，否则「已是最新」会误判');
  });
}

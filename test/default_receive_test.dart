import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/models.dart';

/// 默认接收人：设了之后，资源管理器「通过雨传发送」直接发出去，不再弹选人面板。
///
/// 锁死的契约：
/// 1. 默认接收人落盘（prefs.json），重启后仍然生效；
/// 2. 指向的设备被删除时自动清空，不会让后续发送指向幽灵；
/// 3. 未设置 / 已失效时 defaultReceiveDevice 返回 null，调用方据此回退到选人面板。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  void seed() {
    final state = AppState.instance;
    state.conversations
      ..clear()
      ..addAll([
        Conversation(
          device: LanDevice(
            id: 'dev-a',
            name: '接收机 A',
            ip: '192.168.1.31',
            platform: DevicePlatform.android,
          ),
          messages: [],
        ),
        Conversation(
          device: LanDevice(
            id: 'dev-b',
            name: '接收机 B',
            ip: '192.168.1.32',
            platform: DevicePlatform.windows,
          ),
          messages: [],
        ),
      ]);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('yuchuan_default_receive');
    seed();
    AppState.instance.attachPrefsDir(tmp.path);
    AppState.instance.setDefaultReceivePeer('');
  });

  tearDown(() {
    AppState.instance.attachPrefsDir('');
    AppState.instance.setDefaultReceivePeer('');
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('未设置默认接收人时 defaultReceiveDevice 为 null（走选人面板）', () {
    expect(AppState.instance.defaultReceivePeerId, isEmpty);
    expect(AppState.instance.defaultReceiveDevice, isNull);
  });

  test('设置后解析到对应设备，并落盘到 prefs.json', () {
    final state = AppState.instance;
    state.setDefaultReceivePeer('dev-a');

    expect(state.defaultReceiveDevice?.id, 'dev-a');
    expect(state.defaultReceiveDevice?.displayName, '接收机 A');

    final raw = File('${tmp.path}${Platform.pathSeparator}prefs.json')
        .readAsStringSync();
    expect(raw, contains('"defaultReceivePeer":"dev-a"'));
  });

  test('换一个人设默认：旧的不再是默认', () {
    final state = AppState.instance;
    state.setDefaultReceivePeer('dev-a');
    state.setDefaultReceivePeer('dev-b');
    expect(state.defaultReceivePeerId, 'dev-b');
    expect(state.defaultReceiveDevice?.id, 'dev-b');
  });

  test('取消默认接收：清空并落盘', () {
    final state = AppState.instance;
    state.setDefaultReceivePeer('dev-a');
    state.setDefaultReceivePeer('');
    expect(state.defaultReceivePeerId, isEmpty);
    expect(state.defaultReceiveDevice, isNull);
    final raw = File('${tmp.path}${Platform.pathSeparator}prefs.json')
        .readAsStringSync();
    expect(raw, contains('"defaultReceivePeer":""'));
  });

  test('默认接收人指向的设备被删掉后，解析结果为空（自动回退选人面板）', () {
    final state = AppState.instance;
    state.setDefaultReceivePeer('dev-a');
    // 模拟设备消失（会话列表重建时该 peer 已不存在）
    state.conversations.removeWhere((c) => c.device.id == 'dev-a');
    expect(state.defaultReceiveDevice, isNull,
        reason: '设备不在了就不能悄悄发出去，必须回退到选人面板');
  });

  test('重启（重新 attachPrefsDir）后默认接收人仍在', () {
    AppState.instance.setDefaultReceivePeer('dev-b');
    // 模拟重启：先手工清内存，再重新注入目录从盘上读回
    //（attachPrefsDir('') 只是摘掉目录、不清内存，不能当复位用）。
    AppState.instance.defaultReceivePeerId = '';
    AppState.instance.attachPrefsDir(tmp.path);
    expect(AppState.instance.defaultReceivePeerId, 'dev-b');
  });
}

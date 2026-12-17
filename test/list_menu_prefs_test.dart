import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/appearance.dart';
import 'package:rust_flutter_ui/models.dart';

/// 列表与菜单的行为契约。
///
/// 1. 默认接收设备始终置顶（资源管理器投递的落点，用户设它就是为了不找）；
/// 2. 菜单磨砂参数落盘、可调、可关（0 = 关掉模糊）；
/// 3. 默认接收设备被删掉后不再置顶（否则会顶着一行幽灵）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('yuchuan_list_menu');
    final state = AppState.instance;
    state.conversations
      ..clear()
      ..addAll([
        Conversation(
          device: LanDevice(
            id: 'dev-1',
            name: '甲机',
            ip: '192.168.1.41',
            platform: DevicePlatform.windows,
          ),
          messages: [],
        ),
        Conversation(
          device: LanDevice(
            id: 'dev-2',
            name: '乙机',
            ip: '192.168.1.42',
            platform: DevicePlatform.android,
          ),
          messages: [],
        ),
        Conversation(
          device: LanDevice(
            id: 'dev-3',
            name: '丙机',
            ip: '192.168.1.43',
            platform: DevicePlatform.windows,
          ),
          messages: [],
        ),
      ]);
    state.attachPrefsDir(tmp.path);
    state.setDefaultReceivePeer('');
    AppearanceState.instance.attachDataDir(tmp.path);
  });

  tearDown(() {
    AppState.instance.attachPrefsDir('');
    AppState.instance.setDefaultReceivePeer('');
    AppearanceState.instance.attachDataDir('');
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('默认接收设备被标记出来（列表据此置顶）', () {
    final state = AppState.instance;
    expect(state.defaultReceivePeerId, isEmpty);
    state.setDefaultReceivePeer('dev-3');
    expect(state.defaultReceivePeerId, 'dev-3');
    expect(state.defaultReceiveDevice?.displayName, '丙机');
  });

  test('菜单模糊参数可调并落盘', () {
    final a = AppearanceState.instance;
    a.setMenuBlur(24);
    a.setMenuOpacity(0.66);
    expect(a.menuBlur, 24);
    expect(a.menuOpacity, closeTo(0.66, 0.001));

    final raw = File('${tmp.path}${Platform.pathSeparator}appearance.json')
        .readAsStringSync();
    expect(raw, contains('"menuBlur":24'));
    expect(raw, contains('"menuOpacity":0.66'));
  });

  test('模糊半径 0 = 关闭磨砂（不插 BackdropFilter）', () {
    final a = AppearanceState.instance;
    a.setMenuBlur(0);
    expect(a.menuBlur, 0);
    // 越界值被夹紧，不会把 GPU 拖死
    a.setMenuBlur(999);
    expect(a.menuBlur, 40);
  });

  test('菜单不透明度夹在 0.3 ~ 1（低于 0.3 文字就看不清了）', () {
    final a = AppearanceState.instance;
    a.setMenuOpacity(0);
    expect(a.menuOpacity, closeTo(0.3, 0.001));
    a.setMenuOpacity(2);
    expect(a.menuOpacity, closeTo(1, 0.001));
  });
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/models.dart';
import 'package:rust_flutter_ui/ui/share_target_dialog.dart';

/// 资源管理器右键「通过雨传发送」→ 居中选择联系人面板。
///
/// 锁死的契约：
/// 1. 面板是**居中对话框**（不是底部弹层）；
/// 2. 在线设备排在离线前面；
/// 3. 没选中时「发送」不可点，选中后才可点；
/// 4. 单击选中、双击直接发送；
/// 5. 取消返回 null（调用方据此丢弃这次分享）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void seed() {
    final state = AppState.instance;
    state.conversations
      ..clear()
      ..addAll([
        Conversation(
          device: LanDevice(
            id: 'dev-offline',
            name: '离线机',
            ip: '192.168.1.20',
            platform: DevicePlatform.windows,
            online: false,
          ),
          messages: [],
        ),
        Conversation(
          device: LanDevice(
            id: 'dev-online',
            name: '在线机',
            ip: '192.168.1.21',
            platform: DevicePlatform.android,
          ),
          messages: [],
        ),
      ]);
    state.pendingShareFiles
      ..clear()
      ..add(
          '${Directory.systemTemp.path}${Platform.pathSeparator}投放测试.bin');
    state.pendingShareText = '';
  }

  Future<String?> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1180, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    String? result;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.windows),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                result = await showShareTargetDialog(context);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  setUp(seed);

  testWidgets('居中面板：在线设备排在前面，标题与内容摘要都在', (tester) async {
    await open(tester);

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('发送到设备'), findsOneWidget);
    expect(find.textContaining('1 个文件'), findsOneWidget);

    final onlineY = tester.getCenter(find.text('在线机')).dy;
    final offlineY = tester.getCenter(find.text('离线机')).dy;
    expect(onlineY, lessThan(offlineY),
        reason: '在线设备必须排在离线前面，否则用户得先扫一遍才知道谁能收');
  });

  testWidgets('未选中时发送按钮禁用，单击选中后可用', (tester) async {
    await open(tester);

    // FilledButton.icon 生成的是 FilledButton 的子类，按类型精确匹配找不到，
    // 用 predicate 取真正的按钮实例。
    final sendBtn = find.byWidgetPredicate(
        (w) => w is FilledButton && w.child is! Text);
    expect(tester.widget<FilledButton>(sendBtn).onPressed, isNull,
        reason: '没选联系人时发送必须禁用，避免点了没反应');

    await tester.tap(find.text('在线机'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(sendBtn).onPressed, isNotNull);
  });

  testWidgets('双击直接发送并返回该 peerId', (tester) async {
    String? picked;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.windows),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                picked = await showShareTargetDialog(context);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('在线机'));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.text('在线机'));
    await tester.pumpAndSettle();

    expect(picked, 'dev-online');
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('取消返回 null（调用方据此丢弃分享）', (tester) async {
    String? picked = 'sentinel';
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.windows),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                picked = await showShareTargetDialog(context);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(picked, isNull);
  });

  testWidgets('搜索过滤：输入关键词后只剩匹配项', (tester) async {
    await open(tester);

    await tester.enterText(find.byType(TextField), '离线');
    await tester.pumpAndSettle();
    expect(find.text('离线机'), findsOneWidget);
    expect(find.text('在线机'), findsNothing);
  });
}

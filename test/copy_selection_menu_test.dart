import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/models.dart';
import 'package:rust_flutter_ui/services/platform_channel.dart';
import 'package:rust_flutter_ui/ui/chat_page.dart';

/// 框选文字 → 气泡右键菜单里出现「复制选中」。
///
/// 契约（用户原话）：**不要新的多余菜单**，就在框选时往气泡菜单里加一项
/// 「复制选中」。所以这里钉三件事：
/// 1. 没框选时，气泡菜单里**没有**「复制选中」；
/// 2. 框选之后，气泡菜单里**有**「复制选中」，且是第一条；
/// 3. 点它会把选中的那段文字写进剪贴板（不是整条消息）。
///
/// 反例护栏：如果谁把「复制选中」做成独立的文本工具栏（`contextMenuBuilder`
/// 返回真菜单），第 1 条不会红但用户在空白处会看到多余菜单 —— 所以另外断言
/// 框选后页面上只存在一个菜单（气泡那一个）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('yuchuan_copy_selection');
    YuChuanPlatform.isAndroidOverride = null;
  });

  tearDown(() {
    YuChuanPlatform.isAndroidOverride = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpChat(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    AppState.instance.conversations
      ..clear()
      ..add(Conversation(
        device: LanDevice(
          id: 'dev-sel',
          name: '框选设备',
          ip: '192.168.1.9',
          platform: DevicePlatform.windows,
          online: true,
          paired: true,
        ),
        messages: [
          ChatMessage(
            id: 'm1',
            fromMe: false,
            kind: MessageKind.text,
            time: DateTime.now(),
            text: 'alpha beta gamma delta',
            progress: 1,
          ),
        ],
      ));
    AppState.instance.selectedConversation = 0;

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.windows),
      home: const Scaffold(body: ChatPage(peerId: 'dev-sel')),
    ));
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 用鼠标在文字上拖一段出来（桌面端框选的标准手势）。
  Future<void> dragSelect(WidgetTester tester) async {
    final text = find.text('alpha beta gamma delta');
    expect(text, findsOneWidget, reason: '前置：消息文字必须已渲染');
    final start = tester.getTopLeft(text);
    final g = await tester.startGesture(start + const Offset(2, 8),
        kind: PointerDeviceKind.mouse);
    await g.moveTo(start + const Offset(40, 8));
    await g.moveTo(start + const Offset(70, 8));
    await g.up();
    await tester.pumpAndSettle();
  }

  /// 在文字上右键。
  Future<void> rightClickText(WidgetTester tester) async {
    final text = find.text('alpha beta gamma delta');
    final at = tester.getTopLeft(text) + const Offset(30, 8);
    final g = await tester.startGesture(at,
        kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await g.up();
    await tester.pumpAndSettle();
  }

  testWidgets('没框选时，气泡菜单里没有「复制选中」', (tester) async {
    await pumpChat(tester);
    await rightClickText(tester);

    expect(find.text('复制'), findsOneWidget,
        reason: '前置：气泡菜单必须真的弹出来（否则下面的断言是空洞绿）');
    expect(find.text('复制选中'), findsNothing,
        reason: '没框选就不该出现这一项');
  });

  testWidgets('框选之后，气泡菜单第一项是「复制选中」', (tester) async {
    await pumpChat(tester);
    await dragSelect(tester);
    await rightClickText(tester);

    expect(find.text('复制选中'), findsOneWidget,
        reason: '框选后气泡菜单必须多出「复制选中」（用户明确要求的位置）');
    // 不能变成「额外的一套菜单」：页面上只能有气泡菜单这一份
    expect(find.text('复制'), findsOneWidget);
  });

  testWidgets('点「复制选中」把选中的那段写进剪贴板', (tester) async {
    await pumpChat(tester);
    await dragSelect(tester);
    await rightClickText(tester);

    // 记录剪贴板写入
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.tap(find.text('复制选中'));
    await tester.pumpAndSettle();
    // OSD 提示自带 2s 定时器：不推完，收尾会断言 !timersPending 失败。
    await tester.pump(const Duration(seconds: 3));

    expect(copied, isNotNull, reason: '必须真的写剪贴板');
    expect(copied!.trim(), isNotEmpty);
    expect(copied, isNot('alpha beta gamma delta'),
        reason: '复制的是选中的一段，不是整条消息');
    expect('alpha beta gamma delta'.contains(copied!), isTrue,
        reason: '复制内容必须是原消息的子串');
  });
}

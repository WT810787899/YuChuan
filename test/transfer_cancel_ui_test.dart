import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/models.dart';
import 'package:rust_flutter_ui/ui/chat_page.dart';

/// 传输取消的两条入口（用户需求）：
///
/// 1. 多选气泡时，底下操作条要有「取消全部传输」—— 一次撤掉选中的**未完成**
///    传输卡片，已完成的不能被误伤。
/// 2. 图片气泡：鼠标悬到预览卡片上时，卡片本身浮出取消控件（不必先长按/右键
///    翻菜单）。
///
/// 每条断言都标注「打红条件」，删掉对应实现就会红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 渲染聊天页（宽屏 → 操作条走「图标+文字」分支，便于按文字定位）。
  Future<void> pumpChat(WidgetTester tester, Conversation conv) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    AppState.instance.conversations
      ..clear()
      ..add(conv);
    AppState.instance.selectedConversation = 0;

    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: const Scaffold(body: ChatPage(peerId: 'dev-tx'))));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Conversation convWith(List<ChatMessage> messages) => Conversation(
        device: LanDevice(
          id: 'dev-tx',
          name: '传输设备',
          ip: '192.168.1.9',
          platform: DevicePlatform.windows,
          online: true,
          paired: true,
        ),
        messages: messages,
      );

  /// 当前选中条数（未进入多选 = 0）。
  int selectedCount(WidgetTester tester) {
    final f = find.textContaining('条已选');
    if (f.evaluate().isEmpty) return 0;
    final txt = (f.evaluate().first.widget as Text).data ?? '';
    return int.tryParse(RegExp(r'^(\d+)').firstMatch(txt)?.group(1) ?? '') ?? -1;
  }

  /// 点一下并推进过双击判定窗口（文字气泡的单击要等 300ms 才派发）。
  Future<void> tapSettled(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  /// 进入多选：长按 [target] → 菜单点「多选」。
  Future<void> enterMultiSelect(WidgetTester tester, Finder target) async {
    await tester.longPress(target);
    await tester.pumpAndSettle();
    expect(find.text('多选'), findsOneWidget,
        reason: '前置条件：长按应弹出带「多选」的菜单');
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
  }

  // ==================================================================
  // (a) 多选条：「取消全部传输」
  // ==================================================================
  testWidgets('多选条里的「取消全部传输」只撤掉未完成的传输', (tester) async {
    final sending = ChatMessage(
      id: 'f-sending',
      fromMe: true,
      kind: MessageKind.file,
      time: DateTime.now(),
      fileName: 'big.zip',
      fileSize: 2048,
      progress: 0.4,
    );
    final finished = ChatMessage(
      id: 't-done',
      fromMe: false,
      kind: MessageKind.text,
      time: DateTime.now(),
      text: '已完成',
      progress: 1,
    );
    final conv = convWith([sending, finished]);
    await pumpChat(tester, conv);

    expect(find.text('big.zip').hitTestable(), findsOneWidget,
        reason: '前置条件：文件卡片标题必须真的可点中');

    // 进入多选只能从完成态气泡起手（传输中的气泡菜单里没有「多选」，
    // 见 _showFileMenu: `if (!_active && onStartSelect != null)`）。
    await enterMultiSelect(tester, find.text('已完成'));
    expect(selectedCount(tester), 1, reason: '前置条件：已从完成态消息进入多选');

    // 多选态下再点传输中的文件卡片，把它加进选中集合。
    await tapSettled(tester, find.text('big.zip'));
    expect(selectedCount(tester), 2, reason: '前置条件：传输中的卡片也要能被选中');

    // 打红条件：删掉 _buildSelectionBar 里新增的 action(取消全部传输)。
    expect(find.text('取消全部传输'), findsOneWidget,
        reason: '用户要求：多选气泡的底下菜单要有「取消全部传输」');

    await tapSettled(tester, find.text('取消全部传输'));

    // 打红条件：让 _cancelSelectedTransfers 不筛 progress<1，
    // 或改成不清 _selected —— 下面两条必有一条红。
    expect(conv.messages.any((m) => m.id == 'f-sending'), isFalse,
        reason: '未完成的传输卡片必须被撤掉');
    expect(conv.messages.any((m) => m.id == 't-done'), isTrue,
        reason: '已完成的消息不能被「取消全部传输」误伤');
    expect(selectedCount(tester), 1,
        reason: '取消后只清掉被取消的那条的选中态，剩下的仍是选中态');

    // 收起操作反馈的 Toast 定时器，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('没有未完成传输时「取消全部传输」是禁用态', (tester) async {
    final finished = ChatMessage(
      id: 't-only',
      fromMe: true,
      kind: MessageKind.text,
      time: DateTime.now(),
      text: '只有这条',
      progress: 1,
    );
    final conv = convWith([finished]);
    await pumpChat(tester, conv);

    await enterMultiSelect(tester, find.text('只有这条'));
    await tester.pump(const Duration(seconds: 3));
    expect(selectedCount(tester), 1, reason: '前置条件：应已进入多选');

    // 注意：`TextButton.icon` 返回的是私有子类，`find.byType(TextButton)` 按精确类型
    // 匹配不到它，必须用 `is TextButton` 谓词。
    final btn = tester.widget<TextButton>(find.ancestor(
        of: find.text('取消全部传输'),
        matching: find.byWidgetPredicate((w) => w is TextButton)));
    // 打红条件：把 onPressed 从 pendingTransfers.isEmpty ? null : ... 改成恒非空。
    expect(btn.onPressed, isNull,
        reason: '没有未完成传输时按钮要置灰，不给一个点了只会弹提示的假按钮');
  });

  // ==================================================================
  // (b) 图片气泡：悬浮在卡片上就地取消
  // ==================================================================
  testWidgets('图片气泡悬浮时卡片本身浮出取消按钮，点一下就撤掉传输', (tester) async {
    final img = ChatMessage(
      id: 'img-1',
      fromMe: true,
      kind: MessageKind.image,
      time: DateTime.now(),
      fileName: 'photo.png',
      fileSize: 4096,
      progress: 0.35,
    );
    final conv = convWith([img]);
    await pumpChat(tester, conv);

    expect(find.byType(Hero).hitTestable(), findsWidgets,
        reason: '前置条件：图片气泡的锚点必须可命中');

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();

    // 打红条件：把 _hovered 恒置 true（或删掉 IgnorePointer/AnimatedOpacity），
    // 未悬浮就命中 → 红。
    expect(find.byTooltip('取消传输').hitTestable(), findsNothing,
        reason: '未悬浮时取消按钮不可命中（淡出 + 指针穿透）');

    await mouse.moveTo(tester.getCenter(find.byType(Hero).first));
    await tester.pumpAndSettle();

    // 打红条件：删掉 MouseRegion 的 onEnter（或删掉整个悬浮取消按钮）。
    expect(find.byTooltip('取消传输').hitTestable(), findsOneWidget,
        reason: '用户要求：鼠标悬到图片卡片上要能点取消传输');

    await tester.tap(find.byTooltip('取消传输'));
    await tester.pumpAndSettle();

    // 打红条件：把 onTap 从 _cancelTransfer 改成 _openPreview。
    expect(conv.messages.any((m) => m.id == 'img-1'), isFalse,
        reason: '点取消后这条传输必须从聊天里撤掉');

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('传输已完成的图片气泡不提供悬浮取消', (tester) async {
    final img = ChatMessage(
      id: 'img-2',
      fromMe: true,
      kind: MessageKind.image,
      time: DateTime.now(),
      fileName: 'done.png',
      fileSize: 4096,
      progress: 1,
    );
    final conv = convWith([img]);
    await pumpChat(tester, conv);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(Hero).first));
    await tester.pumpAndSettle();

    // 打红条件：把 showCancel 的 transferring 条件去掉。
    expect(find.byTooltip('取消传输'), findsNothing,
        reason: '传输已完成时不该出现取消按钮');
  });
}
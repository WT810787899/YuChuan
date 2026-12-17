import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/models.dart';
import 'package:rust_flutter_ui/ui/chat_page.dart';

/// 回归：**输入框菜单双端必须一模一样**（用户要求）。
///
/// 背景：之前 Android 端靠 Flutter 自带的文本选择工具栏，条目由框架按
/// 版本拼（有时只有 复制/粘贴，有时多出 翻译/分享），和 PC 右键菜单
/// 对不上。现在两端都从 `_inputMenuActions` 取条目：
///   - 桌面：Listener 拦右键 -> showIconMenu(forcePopup)
///   - Android：contextMenuBuilder 抢占长按 -> 同一条路径
/// 这个测试把「两端条目一致」钉住，避免以后又各走各的。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void seedConversation() {
    final state = AppState.instance;
    state.conversations
      ..clear()
      ..add(Conversation(
        device: LanDevice(
          id: 'dev-menu',
          name: '菜单机',
          ip: '192.168.1.51',
          platform: DevicePlatform.android,
        ),
        messages: [],
      ));
    state.selectedConversation = 0;
    state.onboardingActive = false;
  }

  Future<Offset> pumpChat(
      WidgetTester tester, TargetPlatform platform) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    seedConversation();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: platform),
      home: Scaffold(body: ChatPage(peerId: 'dev-menu')),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    final field = find.byType(TextField).first;
    // 有文字才有选区，菜单里的「剪切/复制/全选」才会出现。
    await tester.enterText(field, '你好雨传');
    await tester.pump();
    // 全选：让「剪切/复制」稳定出现在菜单里。
    final editable = tester.widget<TextField>(field).controller!;
    editable.selection = TextSelection(
      baseOffset: 0,
      extentOffset: editable.text.length,
    );
    await tester.pump();
    return tester.getCenter(field);
  }

  /// 读出当前弹出菜单里的条目（归一化后，按固定顺序）。
  ///
  /// 「粘贴」的文案会随剪贴板内容变化（纯文本 -> 粘贴 / 文件 -> 粘贴文件（N）），
  /// 所以按前缀归一，只比较「有哪些操作」而不是「文案完全相等」。
  List<String> menuLabels(WidgetTester tester) {
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .toList();
    bool has(String prefix) => texts.any((t) => t.startsWith(prefix));
    // 「粘贴」与「粘贴并发送」都以「粘贴」开头，要排除掉后者。
    final hasPaste = texts.any(
      (t) => t.startsWith('粘贴') && !t.startsWith('粘贴并发送'),
    );
    return [
      if (has('剪切')) '剪切',
      if (has('复制')) '复制',
      if (has('全选')) '全选',
      if (has('清空')) '清空',
      if (hasPaste) '粘贴',
      if (has('粘贴并发送')) '粘贴并发送',
    ];
  }

  testWidgets('桌面：右键弹出输入框菜单，条目齐全', (tester) async {
    final center = await pumpChat(tester, TargetPlatform.windows);
    final g = await tester.startGesture(center, buttons: kSecondaryButton);
    await g.up();
    await tester.pumpAndSettle();

    final labels = menuLabels(tester);
    expect(labels, contains('剪切'), reason: '有选区时右键菜单必须有剪切');
    expect(labels, contains('复制'));
    expect(labels, contains('全选'));
    expect(labels, contains('清空'));
    expect(labels, contains('粘贴'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('安卓：长按输入框弹出同一套菜单（不是系统工具栏）', (tester) async {
    final center = await pumpChat(tester, TargetPlatform.android);
    await tester.longPressAt(center);
    await tester.pumpAndSettle();

    final labels = menuLabels(tester);
    expect(labels, contains('剪切'), reason: '长按菜单必须和 PC 右键一致');
    expect(labels, contains('复制'));
    expect(labels, contains('全选'));
    expect(labels, contains('清空'));
    expect(labels, contains('粘贴'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('双端菜单条目完全一致', (tester) async {
    // 桌面
    final desktopCenter = await pumpChat(tester, TargetPlatform.windows);
    final g = await tester.startGesture(desktopCenter, buttons: kSecondaryButton);
    await g.up();
    await tester.pumpAndSettle();
    final desktop = menuLabels(tester);
    // 关掉菜单，换平台重建
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();

    final androidCenter = await pumpChat(tester, TargetPlatform.android);
    await tester.longPressAt(androidCenter);
    await tester.pumpAndSettle();
    final android = menuLabels(tester);

    expect(android, desktop,
        reason: '用户要求：Android 输入框菜单要和 PC 端一模一样');
  });
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/models.dart';
import 'package:rust_flutter_ui/services/platform_channel.dart';
import 'package:rust_flutter_ui/ui/chat_page.dart';

/// 本轮两条用户要求的回归护栏：
///
/// 1. **所有菜单不要有标题** —— 菜单里不再渲染 `header`（文件名 / 设备名 /
///    文件页的文件名）。打红条件：把 `menus.dart` 的 header 渲染块加回来，
///    文件名会同时出现在卡片和菜单里，`find.text('a.txt')` 变成 2。
/// 2. **文件卡片菜单不完整** —— 传输中 / 失败态的卡片只能取消或重试，
///    「转发」「多选」被 `!_active` 藏掉，看着像另一个菜单。现在三种状态
///    的条目集合一致（打开类按本地是否真有文件决定，取消/重发互斥）。
///
/// 每条断言都注明「打什么会把它打红」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('file_card_menu');
  });

  tearDown(() {
    YuChuanPlatform.isAndroidOverride = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// 渲染只有一个文件气泡的聊天页。
  ///
  /// [progress] < 1 且 [failed] = false 就是「传输中」；[failed] = true 是失败态；
  /// 两者都不成立 = 完成态。[filePath] 指向真实存在的临时文件时，卡片才算
  /// 「本地有文件」（`AppState.localFilePath` 只认磁盘上真有的路径）。
  Future<void> pumpCard(
    WidgetTester tester, {
    String fileName = 'a.txt',
    double progress = 1,
    bool failed = false,
    bool fromMe = false,
    String filePath = '',
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    AppState.instance.conversations
      ..clear()
      ..add(Conversation(
        device: LanDevice(
          id: 'dev-f',
          name: '文件设备',
          ip: '192.168.1.9',
          platform: DevicePlatform.windows,
          online: true,
          paired: true,
        ),
        messages: [
          ChatMessage(
            id: 'f1',
            fromMe: fromMe,
            kind: MessageKind.file,
            time: DateTime.now(),
            fileName: fileName,
            fileSize: 1024,
            progress: progress,
            failed: failed,
            filePath: filePath,
          ),
        ],
      ));
    AppState.instance.selectedConversation = 0;

    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: const Scaffold(body: ChatPage(peerId: 'dev-f'))));
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 长按卡片标题弹出文件菜单。
  /// [settle] = false 用于**失败态**：那张卡片画的是不定进度的
  /// CircularProgressIndicator（永远在转），pumpAndSettle 会一直等到超时。
  /// 改用固定帧推进，只要菜单弹出动画（约 180ms）走完就够。
  Future<void> openMenu(WidgetTester tester,
      {String fileName = 'a.txt', bool settle = true}) async {
    expect(find.text(fileName).hitTestable(), findsOneWidget,
        reason: '前置条件：文件卡片标题必须真的可点中，否则后面的断言全是空洞绿');
    await tester.longPress(find.text(fileName));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  testWidgets('传输中的卡片：转发 / 多选 不许被藏掉', (tester) async {
    await pumpCard(tester, progress: 0.4);
    await openMenu(tester);

    // 打红条件：把 `_showFileMenu` 里「转发」「多选」的 `!_active` 判断加回来。
    expect(find.text('转发'), findsOneWidget,
        reason: '传输中也必须能转发（用户反馈：传输中菜单项残缺）');
    expect(find.text('多选'), findsOneWidget,
        reason: '传输中也必须能进多选');
    expect(find.text('取消传输'), findsOneWidget,
        reason: '传输中的卡片必须能取消（回归护栏）');
    expect(find.text('删除'), findsOneWidget,
        reason: '删除项在三种状态下都要在，且文案统一成「删除」');
    // 传输中不该同时出现「重新发送」：两者互斥，同时出现就是分支写错。
    expect(find.text('重新发送'), findsNothing,
        reason: '取消传输与重新发送互斥');
  });

  testWidgets('失败态：转发 / 多选 / 重新发送 全在', (tester) async {
    await pumpCard(tester, failed: true, progress: 0);
    await openMenu(tester, settle: false);

    expect(find.text('重新发送'), findsOneWidget,
        reason: '失败态必须能重发（回归护栏）');
    // 打红条件：失败态原来只走 `else if (m.failed)` 一支，转发/多选被 !_active 挡掉。
    expect(find.text('转发'), findsOneWidget, reason: '失败态也要能转发');
    expect(find.text('多选'), findsOneWidget, reason: '失败态也要能多选');
    expect(find.text('取消传输'), findsNothing,
        reason: '失败的传输已经结束，不该再给「取消传输」');
  });

  testWidgets('完成态且本地有文件：打开类 + 重新发送 + 转发 + 多选 + 删除',
      (tester) async {
    final f = File('${tmp.path}/report.txt')..writeAsStringSync('x');
    await pumpCard(tester,
        fileName: 'report.txt',
        fromMe: true,
        filePath: f.path);
    await openMenu(tester, fileName: 'report.txt');

    expect(find.text('打开文件'), findsOneWidget,
        reason: '本地真有文件才给「打开文件」（AppState.localFilePath 只认磁盘上存在的路径）');
    expect(find.text('打开所在文件夹'), findsOneWidget, reason: '打开类两项成对出现');
    expect(find.text('重新发送'), findsOneWidget,
        reason: '自己发的、源文件还在 → 完成态也能重发（与文字气泡对齐）');
    expect(find.text('转发'), findsOneWidget, reason: '完成态转发（回归护栏）');
    expect(find.text('多选'), findsOneWidget, reason: '完成态多选（回归护栏）');
    expect(find.text('删除'), findsOneWidget, reason: '删除项在');
    expect(find.text('取消传输'), findsNothing, reason: '已完成的卡片没有可取消的传输');
  });

  testWidgets('本地没有文件时不给「打开文件」（避免点了报错的假菜单项）',
      (tester) async {
    await pumpCard(tester, fileName: 'ghost.txt');
    await openMenu(tester, fileName: 'ghost.txt');

    expect(find.text('打开文件'), findsNothing,
        reason: '文件不在本地时，「打开文件」只会弹失败提示，不如不给');
    expect(find.text('转发'), findsOneWidget,
        reason: '但转发/多选/删除不依赖本地文件，必须还在');
  });

  testWidgets('菜单不带标题：文件名只出现一次（卡片上那次）', (tester) async {
    await pumpCard(tester, fileName: 'a.txt');
    await openMenu(tester);

    // 打红条件：`showIconMenu` 恢复 header 渲染（或调用处又传 header），
    // 菜单顶部会多出一份文件名 —— 这里变成 2。
    expect(find.text('a.txt'), findsOneWidget,
        reason: '菜单不许再渲染标题行（用户要求：所有菜单不要有标题）');
  });
}

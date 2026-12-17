import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/ui/menus.dart';

/// 右键菜单的悬浮高亮：**必须画在菜单底色之上**，且明暗两个主题都清晰。
///
/// 反例（踩了两次）：用 InkWell 的 hoverColor。ink 绘制在 Material 背景层
/// 与子级之间，而菜单底是 FrostedPanel 里一层 alpha 0.82 的 Container ——
/// 高亮被盖掉大半。primaryContainer 饱和度高时还看得见，换成 onSurface
/// 低透明度后浅色发白、深色发黑，两头都几乎不可见。
///
/// 这里钉的是**可观测行为**：鼠标移进菜单项后，页面上必须出现一块
/// 非透明的高亮覆盖层。改动前（靠 ink）这个 finder 找不到任何东西。
void main() {
  /// 菜单项里的高亮覆盖层：IgnorePointer 包着带颜色的 AnimatedContainer。
  /// 只匹配**非透明**的，因为未悬浮时它是透明的（不画）。
  final highlightLayer = find.byWidgetPredicate((w) {
    if (w is! IgnorePointer) return false;
    final child = w.child;
    if (child is! AnimatedContainer) return false;
    final d = child.decoration;
    if (d is! BoxDecoration) return false;
    final c = d.color;
    return c != null && c.a > 0;
  });

  Future<void> pumpMenu(WidgetTester tester, Brightness b) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF3B82F6),
      brightness: b,
    );
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(colorScheme: scheme),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () {
                showIconMenu(context, actions: [
                  IconMenuAction(
                    id: 'a',
                    label: '复制',
                    icon: Icons.copy,
                    run: () async {},
                  ),
                ]);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// 把鼠标移进菜单项，返回此刻的高亮色。
  Future<Color?> hoverItem(WidgetTester tester) async {
    final item = find.text('复制');
    expect(item, findsOneWidget, reason: '前置：菜单必须弹出来');
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset.zero);
    addTearDown(g.removePointer);
    await g.moveTo(tester.getCenter(item));
    await tester.pumpAndSettle();
    final f = highlightLayer.evaluate();
    if (f.isEmpty) return null;
    final w = f.first.widget as IgnorePointer;
    final d = (w.child as AnimatedContainer).decoration as BoxDecoration;
    return d.color;
  }

  for (final b in [Brightness.light, Brightness.dark]) {
    testWidgets('${b.name}：悬浮时出现非透明高亮层', (tester) async {
      await pumpMenu(tester, b);
      final color = await hoverItem(tester);
      expect(color, isNotNull,
          reason: '悬浮必须产生一块真实绘制的高亮 —— '
              '靠 InkWell 的 ink 会被 FrostedPanel 的底色盖掉');
    });

    testWidgets('${b.name}：高亮色来自前景色（随主题反转）', (tester) async {
      await pumpMenu(tester, b);
      final color = await hoverItem(tester);
      expect(color, isNotNull);

      final ctx = tester.element(find.text('复制'));
      final scheme = Theme.of(ctx).colorScheme;
      // 必须是 onSurface 的同色叠加：RGB 三通道与 onSurface 一致，只是带了 alpha。
      //
      // **不能断言「灰阶」**：Material 3 的中性色是带色相偏移的（tinted
      // neutral），深色主题下 onSurface 本身就偏一点点蓝，三通道并不相等。
      // primaryContainer 则是明显的彩色，用「与 onSurface 逐通道一致」这条
      // 断言才能把两者区分开。
      final onSurface = scheme.onSurface;
      expect((color!.r - onSurface.r).abs(), lessThan(0.01),
          reason: '高亮层必须来自 onSurface（前景色叠加），不是容器色');
      expect((color.g - onSurface.g).abs(), lessThan(0.01));
      expect((color.b - onSurface.b).abs(), lessThan(0.01));
      // 深浅两个主题下都必须是「提亮/压暗」中可见的一侧，不能全透明
      expect(color.a, greaterThanOrEqualTo(0.05),
          reason: '透明度太低会看不见（用户反馈的「几乎不可见」）');
      expect(color.a, lessThanOrEqualTo(0.25),
          reason: '透明度太高会糊成一片');
      expect(onSurface.a, 1.0);
    });
  }
}

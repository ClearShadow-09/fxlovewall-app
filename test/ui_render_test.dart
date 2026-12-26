// 渲染冒烟测试：验证 UI 组件在当前代码下能正常构建与布局。
//
// 为什么要有这个：Windows 上无法可靠截图（PrintWindow 对 Flutter 的
// GPU 合成面返回缓存帧，SetForegroundWindow 在非交互式上下文会失败），
// 所以改用 widget 测试来实测布局：
//   · 组件能构建（没有 assert / 空指针）
//   · 布局没有溢出（RenderFlex overflow 会被测试框架报成失败）
//   · 关键文案确实渲染出来了
// 这比「编译通过」强得多 —— 溢出和断言错误都是运行时才暴露的。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fxwall/ui/widgets/fx_bottom_nav.dart';
import 'package:fxwall/ui/widgets/fx_side_rail.dart';
import 'package:fxwall/ui/widgets/fx_widgets.dart';

/// 用 Material 3 的种子色主题，避免依赖 SharedPreferences
/// （[FxTheme] 需要 FxSettings，而它要读 SharedPreferences）。
ThemeData _theme({Brightness brightness = Brightness.light}) =>
    ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF315EFB),
        brightness: brightness,
      ),
      // fxRadius 从 cardTheme 读半径，必须给上，否则会回落到默认值。
      cardTheme: CardThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );

Widget _host(Widget child, {Size size = const Size(400, 800)}) {
  return MediaQuery(
    data: MediaQueryData(size: size),
    child: MaterialApp(
      theme: _theme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('底部导航栏渲染且不溢出', (WidgetTester tester) async {
    await tester.pumpWidget(_host(
      FxBottomNav(
        items: const <FxNavItem>[
          FxNavItem(icon: Icons.home_outlined, label: '首页'),
          FxNavItem(icon: Icons.person_outline, label: '我的'),
          FxNavItem(icon: Icons.add, label: '发帖'),
          FxNavItem(icon: Icons.grid_view, label: '其他'),
          FxNavItem(icon: Icons.settings_outlined, label: '设置'),
        ],
        index: 0,
        onChanged: (_) {},
      ),
      size: const Size(400, 200),
    ));
    await tester.pumpAndSettle();

    expect(find.text('首页'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
  });

  testWidgets('导航栏三种形态都能渲染', (WidgetTester tester) async {
    for (final FxNavStyle style in FxNavStyle.values) {
      await tester.pumpWidget(_host(
        FxBottomNav(
          style: style,
          items: const <FxNavItem>[
            FxNavItem(icon: Icons.home_outlined, label: '首页'),
            FxNavItem(icon: Icons.person_outline, label: '我的'),
            FxNavItem(icon: Icons.add, label: '发帖'),
            FxNavItem(icon: Icons.grid_view_outlined, label: '其他'),
            FxNavItem(icon: Icons.settings_outlined, label: '设置'),
          ],
          index: 1,
          onChanged: (_) {},
        ),
        size: const Size(400, 200),
      ));
      // 玻璃层会在首帧后异步初始化 GPU renderer（测试环境里拿不到，
      // 会退回 FakeGlass），所以这里不能只 pump 一次就断言。
      await tester.pumpAndSettle();
      expect(find.text('我的'), findsOneWidget, reason: 'style=$style');
      // 主按钮被拎出去之后，「发帖」只剩图标没有文字标签。
      if (style == FxNavStyle.liquid) {
        expect(find.text('发帖'), findsNothing, reason: 'liquid 下主按钮不显示文字');
      }
    }
  });

  testWidgets('侧边栏展开与收起都能渲染', (WidgetTester tester) async {
    for (final bool collapsed in <bool>[false, true]) {
      await tester.pumpWidget(_host(
        FxSideRail(
          items: const <FxRailItem>[
            FxRailItem(icon: Icons.home_outlined, label: '首页'),
            FxRailItem(icon: Icons.person_outline, label: '我的'),
            FxRailItem(icon: Icons.settings_outlined, label: '设置'),
          ],
          index: 0,
          onChanged: (_) {},
          collapsed: collapsed,
          onToggle: () {},
          versionName: 'v1.2.5-release',
        ),
        size: const Size(800, 600),
      ));
      await tester.pumpAndSettle();

      // 收起时文字应当不渲染（只有图标 + Tooltip）
      if (collapsed) {
        expect(find.text('首页'), findsNothing, reason: 'collapse 后不该有文字');
      } else {
        expect(find.text('首页'), findsOneWidget);
        expect(find.text('v1.2.5-release'), findsOneWidget);
      }
    }
  });

  testWidgets('设置页组件不溢出', (WidgetTester tester) async {
    await tester.pumpWidget(_host(
      SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const FxPageTitle('设置'),
            const FxSectionTitle('外观', accent: Color(0xFF315EFB)),
            const FxLabel('主题模式'),
            const FxSubLabel('这是一个较长的说明文字，用来验证行高 1.45 下的换行表现是否正常，'
                '中文长句子在 12px 字号下应该保持可读。'),
            FxSegmented(
              labels: const <String>['跟随系统', '浅色', '深色'],
              selected: 0,
              onChanged: (_) {},
            ),
            const FxLabel('圆角'),
            FxSegmented(
              labels: const <String>['直角', '较小', '默认', '较大', '大'],
              selected: 2,
              onChanged: (_) {},
            ),
            FxSwitchRow(
              title: '液态玻璃效果',
              subtitle: '毛玻璃 + 高光，浮起式导航栏',
              value: false,
              onChanged: (_) {},
            ),
            FxRow(
              title: '清除缓存',
              subtitle: '清除网页缓存，不会退出登录',
              icon: Icons.delete_outline,
              onTap: () {},
            ),
            FxRow(
              title: '检查更新',
              subtitle: '当前版本 1.2.5-release',
              icon: Icons.system_update_alt,
              onTap: () {},
            ),
            const FxSwatches(selected: 0, onChanged: _noop),
          ],
        ),
      ),
      size: const Size(400, 900),
    ));
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('液态玻璃效果'), findsOneWidget);
    expect(find.text('清除缓存'), findsOneWidget);
  });

  testWidgets('色块选中态切换后仍然渲染', (WidgetTester tester) async {
    int sel = 0;
    await tester.pumpWidget(_host(
      StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) {
          return FxSwatches(
            selected: sel,
            onChanged: (int v) => setState(() => sel = v),
          );
        },
      ),
      size: const Size(400, 300),
    ));
    await tester.pumpAndSettle();

    // 8 个主题色，点第 3 个
    final Finder f = find.byType(GestureDetector);
    expect(f, findsWidgets);
    await tester.tap(f.at(2));
    await tester.pumpAndSettle();
    expect(sel, 2);
  });
}

void _noop(int _) {}

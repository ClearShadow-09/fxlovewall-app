import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// 液态玻璃（Liquid Glass）表面。
///
/// ## 为什么自己写，而不是用现成的包
///
/// 1. **Flutter 3.47.5 SDK 里没有 Liquid Glass API。**
///    已在整个 SDK 里搜过 `Glass` / `glassEffect` / `LiquidGlass`：
///    Cupertino 与 Material 两个库都没有对应组件。官方支持仍在
///    flutter/flutter#170310 推进中，尚未进入 stable。
/// 2. **pub 上的「原生」实现只支持 iOS。**
///    `native_liquid_glass` 与 `liquid_glass_native` 的
///    `flutter.plugin.platforms` 都只有 `ios` —— 本项目要覆盖
///    Android / iOS / Windows 三端，用它们会让 Windows 端完全没有导航栏。
///
/// 所以这里用 `BackdropFilter` 自绘：三端渲染路径完全一致，
/// 不引入任何新依赖，也不受平台可用性影响。
///
/// ## 视觉构成（从下往上）
///
/// 1. **模糊 + 饱和度提升**：真实玻璃不是单纯糊掉，而是把背后的颜色
///    吸亮一点。`ImageFilter.blur` 之后叠一层 `ColorFilter.matrix`
///    做 saturation 增益，这是最关键的一步 —— 少了它只是「毛糙」，
///    不像玻璃。
/// 2. **半透明底**：一层很浅的白色（浅色主题）或很深的黑（深色主题），
///    保证文字始终有足够对比度。
/// 3. **顶部高光**：一条从上到下衰减的白色渐变，模拟光从上方掠过玻璃边缘。
/// 4. **描边**：1px 的半透明白边，勾出玻璃的厚度。
///
/// 高光与描边都集中在 [glassBorder] 里，导航栏与侧边栏共用同一套，
/// 保证两处观感一致。
class FxGlass extends StatelessWidget {
  const FxGlass({
    super.key,
    required this.child,
    this.blurSigma = 24,
    this.tint,
    this.opacity,
    this.borderRadius,
    this.border,
    this.enabled = true,
    this.clipChild = true,
  });

  final Widget child;

  /// 模糊半径。太小会露出背后的锐利边缘，太大则糊成一片。
  /// 24 是「能看清下面有内容，但认不出细节」的甜点值。
  final double blurSigma;

  /// 底色。留空则按主题深浅自动取。
  final Color? tint;

  /// 底色不透明度。留空则按主题深浅自动取。
  final double? opacity;

  /// 圆角。为 null 时不做裁剪（底部导航栏贴边、不需要圆角）。
  final BorderRadius? borderRadius;

  /// 描边。为 null 时用 [FxGlass.glassBorder] 的默认值。
  final Border? border;

  /// false = 完全退化成不透明纯色（用户关掉玻璃效果时走这条）。
  final bool enabled;

  /// 是否裁掉超出圆角的内容。开启时会多一层 clip，一般保持 true。
  final bool clipChild;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;

    // 关闭玻璃效果 → 直接给不透明底色，不建任何滤镜层。
    // 这样低端机上关掉之后是真的省掉了 BackdropFilter 的开销，
    // 而不只是「看起来不透明」。
    if (!enabled) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: borderRadius,
          border: border,
        ),
        child: child,
      );
    }

    final Color base = tint ??
        (dark ? const Color(0xFF1B1B1F) : const Color(0xFFFDFCFF));
    final double a = opacity ?? (dark ? 0.62 : 0.68);

    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            base.withValues(alpha: (a + 0.10).clamp(0.0, 1.0)),
            base.withValues(alpha: a),
            base.withValues(alpha: (a - 0.04).clamp(0.0, 1.0)),
          ],
          stops: const <double>[0.0, 0.45, 1.0],
        ),
        // ⚠️ 有 borderRadius 时 border **必须四边同色**。
        // BoxDecoration 的断言：非均匀边框无法沿圆角正确绘制，
        // 会抛 "The following is not uniform"（widget 测试抓到的真实崩溃）。
        // 所以这里只画一圈统一描边，「上沿更亮」改用 [FxGlass.sheen] 叠加实现。
        border: border ?? FxGlass.glassBorder(dark),
      ),
      child: child,
    );

    if (borderRadius != null && clipChild) {
      content = ClipRRect(borderRadius: borderRadius!, child: content);
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.compose(
          outer: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          // 饱和度 ×1.35：玻璃会把背后的颜色「吸」得更艳，
          // 纯模糊看起来像磨砂塑料，加上饱和度才有通透感。
          inner: const ColorFilter.matrix(<double>[
            1.308, -0.154, -0.154, 0.0, 0.0, //
            -0.154, 1.308, -0.154, 0.0, 0.0, //
            -0.154, -0.154, 1.308, 0.0, 0.0, //
            0.0, 0.0, 0.0, 1.0, 0.0, //
          ]),
        ),
        child: content,
      ),
    );
  }

  /// 玻璃描边。
  ///
  /// ⚠️ **四边必须同色同宽**。`BoxDecoration` 在带 `borderRadius` 时
  /// 无法绘制非均匀边框，会直接抛断言
  /// （`The following is not uniform`）。上沿更亮的效果由 [sheen] 负责。
  static Border glassBorder(bool dark) {
    return Border.all(
      color: Colors.white.withValues(alpha: dark ? 0.14 : 0.55),
      width: 1,
    );
  }

  /// 顶部一道横向掠过的高光。
  ///
  /// 单独抽出来是因为它要**贴在描边上面**才能显出「边缘反光」，
  /// 而描边是在 decoration 里画的，顺序不好控制，所以两者分开叠。
  static Widget sheen({required bool dark, BorderRadius? radius}) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.center,
            colors: <Color>[
              Colors.white.withValues(alpha: dark ? 0.10 : 0.34),
              Colors.white.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    );
  }
}

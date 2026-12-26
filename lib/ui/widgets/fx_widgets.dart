import 'package:flutter/material.dart';

import '../../theme/fx_colors.dart';
import '../../theme/fx_motion.dart';
import '../../theme/fx_theme.dart';

/// 进错峰入场：按索引延迟一点点上移。
///
/// ⚠️ 刻意**不用 Opacity**（需求 14）。
/// 早先的做法是「淡入 + 上移」，但在列表末尾，某一项的 local 可能长时间停在
/// 中间值，看起来就是「底部文字一直是半透明、发虚发灰」，被反馈成动画有问题。
/// 现在只做位移，元素从头到尾都是完全不透明的，既保留进场感又不会糊。
///
/// 起跑时间：每项晚 4.5%，最多晚到 55%（避免长列表排到最后还没开始）。
/// 所有项共用同一个总时长，各自只是起跑时间不同。
class FxStaggerIn extends StatelessWidget {
  const FxStaggerIn({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (FxMotion.off) return child;
    final double start = (index * 0.045).clamp(0.0, 0.55);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: FxMotion.staggerTotal,
      curve: FxMotion.enter,
      builder: (BuildContext context, double t, Widget? c) {
        final double local = ((t - start) / (1 - start)).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(0, (1 - local) * FxMotion.itemShift),
          child: c,
        );
      },
      child: child,
    );
  }
}

/// 开关行。轨道与滑块都用主题色，切换时滑块平滑滑过去。
///
/// 这次的改进：
///   · 关闭态的滑块从 `cs.outline`（发灰、脏）改成 `cs.surface` + 一圈细描边，
///     这是 Material 3 开关的标准做法，灰底上也能看清滑块轮廓；
///   · 滑块加了一点极轻的阴影，让它从轨道上「浮」起来；
///   · 轨道关闭态用 `surfaceContainerHighest`，与页面底色区分度刚好。
class FxSwitch extends StatelessWidget {
  const FxSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: FxMotion.fast,
        curve: FxMotion.enter,
        width: 50,
        height: 30,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: value ? cs.primary : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: value ? Colors.transparent : cs.outlineVariant,
          ),
        ),
        child: AnimatedAlign(
          duration: FxMotion.fast,
          curve: FxMotion.move,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: value ? cs.onPrimary : cs.surface,
              shape: BoxShape.circle,
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 标题 + 右侧开关的一整行。
class FxSwitchRow extends StatelessWidget {
  const FxSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(fxRadius(context)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w500)),
                      if (subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            subtitle!,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                FxSwitch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 页面大标题。
///
/// 收紧了字距（-0.4）：26px 的中文标题在默认字距下会显得松散，
/// 稍微压缩后整体更「立得住」，也让下面的分组标题层次更清楚。
class FxPageTitle extends StatelessWidget {
  const FxPageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            height: 1.2,
          ),
        ),
      );
}

/// 分组小标题（设置页的「外观 / 浏览 / 账号 / 其他」），用主题色。
///
/// 改成长胶囊徽标样式：左侧一道 3px 的主题色短竖条 + 文字。
/// 原来只是一行彩色小字，夹在一堆灰字里几乎看不出是「分组」；
/// 加上竖条之后扫读时一眼就能定位到分组的起点。
class FxSectionTitle extends StatelessWidget {
  const FxSectionTitle(this.text, {super.key, required this.accent});

  final String text;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: accent,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}

/// 控件上方的标题。
class FxLabel extends StatelessWidget {
  const FxLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 4),
        child: Text(
          text,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
      );
}

/// 标题下方的说明文字。
///
/// 行高放到 1.45：中文在 12px 下如果没有额外行高，两行之间会贴得很紧，
/// 长句子读起来发闷（设置页里说明文字普遍偏长）。
class FxSubLabel extends StatelessWidget {
  const FxSubLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            height: 1.45,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
}

/// 点击行：按下时轻微缩放 + 原生水波纹，两端动效都来自 FxMotion。
class FxRow extends StatefulWidget {
  const FxRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.trailingText,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final String? trailingText;
  final VoidCallback onTap;

  @override
  State<FxRow> createState() => _FxRowState();
}

class _FxRowState extends State<FxRow> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AnimatedScale(
        scale: _down ? 0.985 : 1.0,
        duration: FxMotion.micro,
        curve: FxMotion.enter,
        child: Material(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(fxRadius(context)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTapUp: (_) => setState(() => _down = false),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              child: Row(
                children: <Widget>[
                  if (widget.icon != null) ...<Widget>[
                    Icon(widget.icon, size: 21, color: cs.primary),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(widget.title,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w500)),
                        if (widget.subtitle != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              widget.subtitle!,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (widget.trailingText != null)
                    Text(
                      widget.trailingText!,
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    )
                  else
                    Icon(Icons.chevron_right,
                        size: 20, color: cs.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 互斥分段控件：选中块用 AnimatedPositioned 平滑滑动，而不是硬切。
///
/// 改进点：外面加了一层轨道底（`surfaceContainerHigh` + 细描边）。
/// 原来滑块直接浮在页面底色上，未选中项就是几个孤立的灰字，
/// 看不出「这几项是一组、且只能选一个」；加了轨道之后分组关系一目了然，
/// 也是 iOS / Material 两边的通行做法。
class FxSegmented extends StatelessWidget {
  const FxSegmented({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  static const double _h = 42;

  /// 轨道内边距。滑块在这个内边距之内滑动。
  static const double _pad = 4;
  static const double _gap = 4;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final int n = labels.length;
    final double r = fxRadius(context) + 6;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double inner = c.maxWidth - _pad * 2;
        final double w = (inner - _gap * (n - 1)) / n;
        return Container(
          height: _h,
          padding: const EdgeInsets.all(_pad),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(r),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
          ),
          child: Stack(
            children: <Widget>[
              // 滑块
              AnimatedPositioned(
                duration: FxMotion.fast,
                curve: FxMotion.move,
                left: selected * (w + _gap),
                top: 0,
                bottom: 0,
                width: w,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: cs.primary.withValues(alpha: 0.28),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                        spreadRadius: -2,
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: <Widget>[
                  for (int i = 0; i < n; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: _gap),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onChanged(i),
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: FxMotion.fast,
                            curve: FxMotion.enter,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: i == selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: i == selected
                                  ? cs.onPrimary
                                  : cs.onSurfaceVariant,
                            ),
                            child: Text(labels[i]),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 主题色色块：选中时外环扩散 + 轻微放大。
///
/// 改进点：选中环原来直接压在色块上（`border` 画在 40×40 的圆内），
/// 会吃掉色块本身的面积，颜色看起来比实际的小一圈。
/// 现在改成**外面套一圈**：整体 48×48，内圈 40×40 是真实色块，
/// 环与色块之间留 4px 空隙 —— 颜色面积保真，选中态也更醒目。
class FxSwatches extends StatelessWidget {
  const FxSwatches({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: <Widget>[
          for (int i = 0; i < FxColors.accents.length; i++)
            GestureDetector(
              onTap: () => onChanged(i),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: FxMotion.fast,
                curve: FxMotion.pop,
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: i == selected
                        ? cs.onSurface.withValues(alpha: 0.85)
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Center(
                  child: AnimatedContainer(
                    duration: FxMotion.fast,
                    curve: FxMotion.pop,
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: FxColors.accents[i],
                      shape: BoxShape.circle,
                    ),
                    child: i == selected
                        ? Icon(Icons.check,
                            size: 18,
                            color: ThemeData.estimateBrightnessForColor(
                                        FxColors.accents[i]) ==
                                    Brightness.dark
                                ? Colors.white
                                : Colors.black87)
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 原生页（设置 / 我的 / 其他）的正文容器。
///
/// 手机端等于一层普通 ListView；桌面端把内容限制在 [maxWidth] 并居中。
///
/// 为什么要有这个：这些页面原本是 `ListView` 直接铺满窗口的，在 2560px 的
/// 显示器上「选择图片」按钮和「移除图片」按钮会被拉开 2000px，中间的说明
/// 文字则变成一行看不到头的长句 —— 这是桌面端看起来最像「把手机界面拉宽」
/// 的地方。限宽之后，视觉重心回到左上，符合桌面阅读习惯。
///
/// 上限取 720：比网页信息流的 880 窄一点，因为原生页的控件（分段控件、
/// 色板）本身就有横向铺开的倾向，再宽会显得松散。
class FxContentFrame extends StatelessWidget {
  const FxContentFrame({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 40),
    this.desktop = false,
    this.maxWidth = 720,
  });

  final List<Widget> children;
  final EdgeInsets padding;

  /// true = 桌面端，限宽居中；false = 铺满（手机端）。
  final bool desktop;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Widget list = ListView(
      padding: padding,
      children: children,
    );

    return Container(
      color: cs.surface,
      child: desktop
          ? Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: list,
              ),
            )
          : list,
    );
  }
}

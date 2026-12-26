import 'package:flutter/material.dart';

import '../../theme/fx_motion.dart';

/// 首页顶部的搜索框 + 「最新 / 最热门 / 手气不错」胶囊 + 「今日幸运物品」。
///
/// 两种版式，由 [desktop] 决定：
///   · 手机版：搜索框独占一行（高 48），胶囊一行，幸运物品一行 —— 竖向三行。
///   · 桌面版：搜索框 + 三个胶囊 + 幸运物品**压成一行工具栏**（高 40）。
///     桌面窗口宽度足够，继续照搬手机的竖排只会让人怀疑这是个套壳网页。
///
/// 视觉对齐旧 Kotlin 版：描边圆角输入框（无浮标「标签」，那是早期已删掉的失误），
/// 选中胶囊 = 实心主题色 + 白字，未选中 = 浅色底 + 主题色字。
///
/// v1.1.0 改动（需求 1）：
///   · 「手气不错」从站点里那行（本就被 CSS 隐藏）挪到「最热门」同一排
///   · 三个胶囊整体缩小一号（高 40→34，字号 14→13，图标 17→15，内边距 18→13）
///   · 下方加一行「今日幸运物品」——主题色可交互纯文字，不是按钮
class FxTopBar extends StatefulWidget {
  const FxTopBar({
    super.key,
    required this.query,
    required this.sort,
    required this.onSearch,
    required this.onSort,
    required this.onLuckyPost,
    required this.onLuckyItem,
    this.luckyText,
    this.desktop = false,
    this.embedded = false,
    this.showSearch = true,
    this.contentLeftRatio = -1,
    this.contentWidthRatio = -1,
  });

  final String query;
  final String sort;
  final ValueChanged<String> onSearch;
  final ValueChanged<String> onSort;

  /// 手气不错：跳站点的 /lucky-post（随机打开一条公开帖子）。
  final VoidCallback onLuckyPost;

  /// 今日幸运物品：直接打 /daily-lucky-item。
  final VoidCallback onLuckyItem;

  /// 抽到的文字（需求 2）。非空时**替换**「今日幸运物品」这行文字本身，
  /// 而不是另弹一个层 —— 结果就长在用户刚才点的地方。
  final String? luckyText;

  /// 桌面端：压成单行工具栏。
  final bool desktop;

  /// 桌面端且嵌在「右侧圆角卡片」里时用（微信电脑版式外壳）。
  ///
  /// 差别只有两处：**不再画自己的底色与底边线**（卡片已经是白底，再画一
  /// 条线就等于卡片中间横着一道缝），左右内边距改由卡片外层给
  /// （[contentLeftRatio] 那套实测比例在卡片内是错的坐标系）。
  final bool embedded;

  /// 是否画搜索框。手机端有常驻的浮动搜索胶囊（[FxFloatingSearch]），
  /// 顶栏里再画一个就是两个搜索框；传 false 只留排序胶囊和幸运物品。
  final bool showSearch;

  /// 网页内容列相对视口左边 / 宽度的比例，由调用方从 WebView 里实测得到。
  ///
  /// -1 表示还没量到（首帧、或网页尚未注入完成），此时退回 CSS 断点估算。
  /// 有值时**必须**用它：WebView 的 CSS 视口宽和 Flutter 的逻辑宽不是同一个
  /// 数（实测 1600px 窗口下 CSS 视口是 1208），两边各自套断点算上限必然不同，
  /// 顶栏左缘就会和帖子卡片左缘错开十几像素，一眼看出上面原生、下面网页。
  /// 比例与任何缩放系数都无关，所以乘出来的位置必然同像素。
  final double contentLeftRatio;
  final double contentWidthRatio;

  @override
  State<FxTopBar> createState() => _FxTopBarState();
}

class _FxTopBarState extends State<FxTopBar> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.query);
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (mounted) setState(() => _focused = _focus.hasFocus);
    });
    // 输入内容变化要重建，否则「清空」按钮永远不出现
    // （原来的实现只在焦点变化和点清空时才 setState）。
    _ctrl.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    if (widget.desktop) {
      final Widget inner = LayoutBuilder(
        builder: (BuildContext ctx, BoxConstraints c) {
          final double w = c.maxWidth;
          // 用网页实测的**内容区**比例做左右内边距，直接贴住卡片左缘。
          //
          // 为什么不用 Center + ConstrainedBox(maxWidth: cap)：
          // 那条路要求「框居中」与「容器居中」恰好等价，再加内边距就容易
          // 把缩进算两遍 —— 实测顶栏会整体偏出一个 padding-left（约 54px）。
          // 直接给左右 padding 是幂等的：左缘 = w × 左比例，右缘 = w ×
          // (1 - 左比例 - 宽比例)，不论中间内容多宽都不会偏。
          //
          // 嵌在卡片里（[embedded]）时那套比例失效：坐标原点已经变成卡片
          // 左上角，再乘一次视口比例会把内容推到卡片外面。此时固定 20px，
          // 与卡片自己的内边距对齐。
          final bool measured = !widget.embedded &&
              widget.contentLeftRatio >= 0 &&
              widget.contentWidthRatio > 0;
          final double leftPad = widget.embedded
              ? 20
              : (measured
                  ? (w * widget.contentLeftRatio).clamp(0.0, w)
                  : (w >= 1500
                      ? (w - 900) / 2
                      : (w >= 1200 ? (w - 820) / 2 : 14.0)));
          final double rightPad = widget.embedded
              ? 20
              : (measured
                  ? (w *
                          (1 -
                              widget.contentLeftRatio -
                              widget.contentWidthRatio))
                      .clamp(0.0, w)
                  : leftPad);
          return Padding(
            padding: EdgeInsets.fromLTRB(leftPad, 11, rightPad, 11),
            child: Row(
              children: <Widget>[
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: _searchBox(cs, height: 40),
                  ),
                ),
                const SizedBox(width: 14),
                ..._pills(),
                const SizedBox(width: 14),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _LuckyItemLink(
                      onTap: widget.onLuckyItem,
                      result: widget.luckyText,
                      dense: true,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );

      // 卡片内嵌时不画底色和底边线：卡片本身是白底 + 圆角 + 阴影，
      // 再横一道线就是把卡片从中间劈开。这条线原来用于「把工具栏和
      // 信息流分开」，而现在分开它们的是卡片自己的边界。
      if (widget.embedded) return inner;

      return DecoratedBox(
        // 桌面工具栏给一条底边线，和下方的信息流分开 —— 桌面应用里
        // 悬浮在无边界背景上的控件会显得没着落。
        decoration: BoxDecoration(
          color: cs.surface,
          border: Border(
            bottom: BorderSide(
              color: cs.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
        ),
        child: inner,
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (widget.showSearch) ...<Widget>[
            _searchBox(cs, height: 48),
            const SizedBox(height: 10),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: _pills()),
          ),
          const SizedBox(height: 8),
          _LuckyItemLink(onTap: widget.onLuckyItem, result: widget.luckyText),
        ],
      ),
    );
  }

  /// 搜索框：聚焦时描边过渡到主题色（AnimatedContainer）。
  ///
  /// 给了很浅的填充底（surfaceContainerHigh）：原来只有一圈描边，
  /// 在浅色页面上看起来像个「空框」，不像可以输入的地方。
  /// 聚焦时底色再提亮一档，强化「正在输入」的反馈。
  Widget _searchBox(ColorScheme cs, {required double height}) {
    return AnimatedContainer(
      duration: FxMotion.fast,
      curve: FxMotion.enter,
      height: height,
      decoration: BoxDecoration(
        color: _focused ? cs.surfaceContainerHighest : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(_radius(context)),
        border: Border.all(
          color: _focused ? cs.primary : cs.outlineVariant,
          width: _focused ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 13),
          AnimatedSwitcher(
            duration: FxMotion.fast,
            child: Icon(
              Icons.search,
              key: ValueKey<bool>(_focused),
              size: 19,
              color: _focused ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: TextField(
              controller: _ctrl,
              focusNode: _focus,
              textInputAction: TextInputAction.search,
              onSubmitted: widget.onSearch,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText:
                    widget.desktop ? '搜索标签、关键词或帖子编号' : '搜索标签、关键词或帖子编号（如 12）',
                hintStyle: TextStyle(fontSize: 13, color: cs.outline),
              ),
            ),
          ),
          if (_ctrl.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close, size: 17),
              visualDensity: VisualDensity.compact,
              color: cs.onSurfaceVariant,
              tooltip: '清空',
              onPressed: () {
                _ctrl.clear();
                widget.onSearch('');
              },
            ),
          const SizedBox(width: 2),
        ],
      ),
    );
  }

  /// 三个胶囊。整体缩小一号：高 34 / 字号 13 / 内边距 13。
  List<Widget> _pills() => <Widget>[
        _Pill(
          label: '最新',
          icon: Icons.mail_outline,
          active: widget.sort != 'hot',
          onTap: () => widget.onSort('latest'),
        ),
        const SizedBox(width: 8),
        _Pill(
          label: '最热门',
          icon: Icons.local_fire_department_outlined,
          active: widget.sort == 'hot',
          onTap: () => widget.onSort('hot'),
        ),
        const SizedBox(width: 8),
        _Pill(
          label: '手气不错',
          icon: Icons.casino_outlined,
          active: false,
          ghost: true,
          onTap: widget.onLuckyPost,
        ),
      ];

  double _radius(BuildContext context) {
    final ShapeBorder? s = Theme.of(context).cardTheme.shape;
    if (s is RoundedRectangleBorder) {
      return s.borderRadius.resolve(TextDirection.ltr).topLeft.x * 1.5;
    }
    return 14;
  }
}

/// 「今日幸运物品」：主题色纯文字，可点，带按下缩放 —— 刻意不做成按钮。
///
/// 需求 2：抽到结果后，**这行文字本身**换成服务端返回的那句随机串
/// （例如「今日请注意……」），不再弹底部弹层。抽到之后仍然可点，
/// 但服务端对同一账号每天只给一次结果，重复点会返回同一句。
class _LuckyItemLink extends StatefulWidget {
  const _LuckyItemLink({
    required this.onTap,
    this.result,
    this.dense = false,
  });

  final VoidCallback onTap;

  /// 非空 = 已抽到，直接显示它，不再显示「今日幸运物品」。
  final String? result;

  /// 桌面工具栏里用：整体缩小、超长省略。
  final bool dense;

  @override
  State<_LuckyItemLink> createState() => _LuckyItemLinkState();
}

class _LuckyItemLinkState extends State<_LuckyItemLink> {
  bool _down = false;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool got = (widget.result ?? '').trim().isNotEmpty;
    final String label = got ? widget.result!.trim() : '今日幸运物品';

    final Widget text = Text(
      label,
      key: ValueKey<String>(label),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: widget.dense ? 12.5 : 13.5,
        fontWeight: FontWeight.w600,
        height: widget.dense ? 1.2 : 1.5,
        color: cs.primary,
        decoration: got ? TextDecoration.none : TextDecoration.underline,
        decorationColor: cs.primary.withValues(alpha: 0.45),
        decorationThickness: 1,
      ),
    );

    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: () async {
          setState(() => _busy = true);
          await Future<void>.delayed(const Duration(milliseconds: 220));
          if (mounted) setState(() => _busy = false);
          widget.onTap();
        },
        child: Tooltip(
          message: got ? label : '每日随机一句话',
          waitDuration: const Duration(milliseconds: 600),
          child: AnimatedScale(
            scale: _down ? 0.96 : 1.0,
            duration: FxMotion.micro,
            curve: FxMotion.enter,
            child: AnimatedOpacity(
              opacity: _busy ? 0.55 : 1.0,
              duration: FxMotion.fast,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: widget.dense ? 2 : 4),
                // 文字换成结果后可能变长，用 AnimatedSize 让这一行的高度
                // 平滑变化，而不是把下面的内容硬顶一下
                child: AnimatedSize(
                  duration: FxMotion.fast,
                  curve: FxMotion.enter,
                  alignment: Alignment.centerLeft,
                  child: AnimatedSwitcher(
                    duration: FxMotion.fast,
                    switchInCurve: FxMotion.enter,
                    switchOutCurve: FxMotion.exit,
                    transitionBuilder: (Widget child, Animation<double> a) =>
                        FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.18),
                          end: Offset.zero,
                        ).animate(a),
                        child: child,
                      ),
                    ),
                    child: text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 筛选胶囊。选中/未选中之间用 AnimatedContainer 过渡底色与文字色。
///
/// [ghost] 用于「手气不错」：它不是一个筛选状态，所以永远不点亮，
/// 只在按下时轻微变深，避免和「最新 / 最热门」的二选一语义混淆。
class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
    this.ghost = false,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final bool ghost;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: FxMotion.fast,
        curve: FxMotion.enter,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: active ? cs.primary : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          children: <Widget>[
            AnimatedScale(
              scale: active ? 1.0 : 0.94,
              duration: FxMotion.fast,
              curve: FxMotion.pop,
              child: Icon(
                icon,
                size: 15,
                color: active
                    ? cs.onPrimary
                    : (ghost ? cs.primary : cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 6),
            AnimatedDefaultTextStyle(
              duration: FxMotion.fast,
              curve: FxMotion.enter,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: active
                    ? cs.onPrimary
                    : (ghost ? cs.primary : cs.onSurfaceVariant),
              ),
              child: Text(label),
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

import '../../theme/fx_motion.dart';
import 'fx_glass.dart';

/// 常驻在网页顶部的浮动搜索框。
///
/// ## 为什么它不放在 [_FxTopBar] 里
///
/// 用户要求（m05154）「搜索栏改为常驻顶部的 liquid glass 文本框」。顶栏
/// 只在「首页信息流」那一个页面显示（`_showTopBar`），进了帖子详情就整条
/// 消失 —— 而搜索恰恰是用户在任意网页上都想用的东西。所以它必须脱离顶栏，
/// 作为一层覆盖物直接压在 WebView 之上。
///
/// ## 为什么它不挡网页的点击
///
/// 它只有胶囊那么高，外面那一圈用 [IgnorePointer] 放过去；胶囊本身是
/// [GestureDetector]，点它才拦事件。这样网页的首屏内容仍然能滚能点。
///
/// ## 形态
///
/// 静止：居中的浮空胶囊，宽 [expandedWidthFactor]，里面是放大镜 + 提示文字。
/// 滚动：【略微收缩】窄到 [collapsedWidthFactor]、矮 4px，提示文字换成
/// 当前关键词（没关键词就只剩放大镜），像 iOS 的 collapsed search bar。
/// 点击：展开成接近满宽的可输入框，键盘弹出，提交后收起。
class FxFloatingSearch extends StatefulWidget {
  const FxFloatingSearch({
    super.key,
    required this.query,
    required this.onSearch,
    this.collapsed = false,
    this.visible = true,
    this.topPadding = 10,
    this.glass = true,
  });

  /// 当前生效的关键词（来自 home_shell 的 `_query`）。
  final String query;

  final ValueChanged<String> onSearch;

  /// 网页往下滚了一段就传 true，胶囊据此收缩。
  final bool collapsed;

  /// 只在网页层可见。原生页（我的 / 设置 / 发帖）不显示。
  final bool visible;

  final double topPadding;

  /// 是否用液态玻璃。设置里关掉玻璃效果时传 false，外壳退回实色输入框。
  final bool glass;

  /// 展开态的宽度占屏比。留 12px 边距，和底部导航的 [outerMargin] 一致。
  static const double expandedWidthFactor = 0.94;

  /// 收缩态的宽度占屏比。
  static const double collapsedWidthFactor = 0.66;

  /// 展开态高度。
  static const double expandedHeight = 46;

  /// 收缩态高度。
  static const double collapsedHeight = 42;

  @override
  State<FxFloatingSearch> createState() => _FxFloatingSearchState();
}

class _FxFloatingSearchState extends State<FxFloatingSearch> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.query);
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  /// 收起状态下不要重建 TextField 的焦点，所以用两个不同的子树。
  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!mounted) return;
      setState(() => _focused = _focus.hasFocus);
    });
    _ctrl.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant FxFloatingSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部改了关键词（清空按钮、点「手气不错」回来等）要同步到输入框，
    // 但**正在输入时不要抢**：那会把用户刚敲的字覆盖掉。
    if (!_focused && oldWidget.query != widget.query) {
      _ctrl.text = widget.query;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit(String v) {
    _focus.unfocus();
    widget.onSearch(v.trim());
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.shrink();

    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final double w = MediaQuery.sizeOf(context).width;
    // 展开时留出的左右边距，和底部导航胶囊保持一致。
    final double expandedW = w * FxFloatingSearch.expandedWidthFactor;
    final double shrunkW = w * FxFloatingSearch.collapsedWidthFactor;
    // 有焦点就必须是展开态：收缩着打字看不见自己在打什么。
    final bool collapsed = widget.collapsed && !_focused;
    final double width = collapsed ? shrunkW : expandedW;
    final double height = collapsed
        ? FxFloatingSearch.collapsedHeight
        : FxFloatingSearch.expandedHeight;
    final double radius = height / 2;

    return Padding(
      padding: EdgeInsets.fromLTRB(12, widget.topPadding, 12, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          AnimatedContainer(
            duration: FxMotion.medium,
            curve: FxMotion.enter,
            width: width,
            height: height,
            child: _glassShell(
              dark: dark,
              radius: radius,
              child: collapsed
                  ? _collapsedBody(context, dark)
                  : _expandedBody(context, dark, height),
            ),
          ),
        ],
      ),
    );
  }

  /// 玻璃外壳。
  ///
  /// Android / iOS 上走 `liquid_glass_renderer` 的真折射（与底部导航同一套
  /// 管线，WebView 走 TLHC 所以能采到网页像素）。桌面端拿不到 Flutter GPU，
  /// 退回项目自写的 [FxGlass]，那也是个 BackdropFilter，只是没有色散。
  ///
  /// `glass == false`（设置里关掉了液态玻璃）时退回**普通浮起的输入框**：
  /// 实色底 + 1px 描边 + 轻投影，不再采样背景。用户明确要求「liquid glass
  /// 关闭时搜索框也要变成原来的形式」，否则关掉玻璃后这一条还是半透明的，
  /// 就没法解释为什么其它地方都变实色了。
  Widget _glassShell({
    required bool dark,
    required double radius,
    required Widget child,
  }) {
    if (!widget.glass) {
      final ColorScheme cs = Theme.of(context).colorScheme;
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: cs.surfaceContainerLow,
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: dark ? 0.70 : 0.55),
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.34 : 0.06),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      );
    }

    final bool liquid = Platform.isAndroid || Platform.isIOS;

    if (!liquid) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.40 : 0.10),
              blurRadius: 22,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FxGlass(
          borderRadius: BorderRadius.circular(radius),
          blurSigma: 24,
          child: child,
        ),
      );
    }

    return LiquidGlassLayer(
      settings: LiquidGlassSettings.ios27Regular(
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
      child: LiquidGlass.grouped(
        shape: LiquidRoundedSuperellipse(borderRadius: radius),
        shadows: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.42 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
        child: child,
      ),
    );
  }

  /// 收缩态：只剩放大镜 + 一行字。整块可点，点开就是展开 + 聚焦。
  Widget _collapsedBody(BuildContext context, bool dark) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final String text = widget.query.isEmpty ? '搜索' : widget.query;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _focus.requestFocus(),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(Icons.search, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  /// 展开态：真正的输入框。
  Widget _expandedBody(BuildContext context, bool dark, double height) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        const SizedBox(width: 14),
        Icon(
          Icons.search,
          size: 19,
          color: _focused ? cs.primary : cs.onSurfaceVariant,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: TextField(
            controller: _ctrl,
            focusNode: _focus,
            textInputAction: TextInputAction.search,
            onSubmitted: _submit,
            style: const TextStyle(fontSize: 13.5),
            // 玻璃底色上不要再叠一层填充，否则胶囊会变成两块色。
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              hintText: '搜索标签、关键词或帖子编号',
              hintStyle: TextStyle(fontSize: 13.5, color: cs.outline),
            ),
          ),
        ),
        if (_ctrl.text.isNotEmpty)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _ctrl.clear();
              _focus.unfocus();
              widget.onSearch('');
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Icon(Icons.close, size: 17, color: cs.onSurfaceVariant),
            ),
          )
        else
          const SizedBox(width: 14),
      ],
    );
  }
}

/// 给展开态的输入框加一层「点空白处收起」的手势区域。
///
/// 单独抽出来是因为 [_FxFloatingSearch] 自己只有胶囊那么大，外面那圈如果
/// 直接吃掉点击，网页就点不动了；只在**已经聚焦**时才铺这层，用户点网页
/// 第一下等于「收起搜索」，第二下才是网页自己的点击 —— 这是 iOS 的行为。
class FxFloatingSearchDismissArea extends StatelessWidget {
  const FxFloatingSearchDismissArea({
    super.key,
    required this.active,
    required this.onDismiss,
    required this.child,
  });

  final bool active;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    return Stack(
      children: <Widget>[
        child,
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              FocusManager.instance.primaryFocus?.unfocus();
              onDismiss();
            },
          ),
        ),
      ],
    );
  }
}

/// 让系统状态栏在搜索胶囊浮在浅色网页上时仍是深色图标。
///
/// WebView 会把内容顶到状态栏下面，安卓默认沿用「上一个页面」的图标色，
/// 于是在白底网页上会变成看不见的白字。这里显式写一次。
void applyFloatingSearchSystemUi() {
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );
}

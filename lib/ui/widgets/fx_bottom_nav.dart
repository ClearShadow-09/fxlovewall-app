import 'package:flutter/material.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

import '../../theme/fx_motion.dart';
import 'fx_glass.dart';

class FxNavItem {
  const FxNavItem({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// 底部导航栏的三种形态。
///
/// 为什么分三种而不是一个 `glass` 布尔：手机端和桌面端要的玻璃**不是同一种
/// 东西**。手机的 GPU 能跑 Impeller 运行时着色器，可以做真的折射、色散和
/// 边缘高光；Windows 上那条管线不可用（见 [FxGlass] 的注释），只能退到
/// BackdropFilter 的模糊 + 提饱和。两者的实现、参数、失败模式都不一样，
/// 用一个开关硬压进同一个分支只会写出一堆 `if (Platform.isWindows)`。
enum FxNavStyle {
  /// 贴边的纯色条，完全不透明。设置里关掉玻璃效果时用这个。
  flat,

  /// 悬浮玻璃胶囊，用项目自带的 [FxGlass]（BackdropFilter + 提饱和）。
  /// 桌面端用这个 —— Windows 拿不到 Flutter GPU。
  glass,

  /// 悬浮玻璃胶囊 + 中间独立的圆形主按钮，用 `liquid_glass_renderer` 的
  /// GPU 折射实现。手机端用这个。
  ///
  /// 这一形态的选中指示器是**可拖动的**：按住左右拖，白玻璃块会跟着手指
  /// 走并被拉长（像一团被拉扯的液体），松手弹回最近的一格并切换页面。
  /// 详见 [_LiquidBar]。
  liquid,
}

/// 底部导航栏。
///
/// 布局沿用 1.2.6 定的数字（改之前先在这里改）：
///   · 整条不贴屏幕左右边，左右各留 [outerMargin]；
///   · 高度 [barHeight]；
///   · 圆角取高度的一半 —— 视觉上是标准胶囊。
///
/// ## 为什么 [FxNavStyle.liquid] 下中间那一项会被单独拎出来
///
/// 「发帖」是这个应用唯一的**创作入口**，其余四项都是「看」。iOS 27 的
/// 底部栏天生就是这个分法：一条胶囊装浏览项，右侧一个圆形玻璃按钮装主操作
/// （官方 example 的 `ios_bottom_bar.dart` 就是这么排的）。中间项被拎出去
/// 之后，胶囊里剩下偶数个 tab，左右两侧自然对称，也不用再在胶囊里挤一个
/// 视觉权重明显不同的格子。
///
/// 触发条件写死成「liquid + tab 数为 ≥5 的奇数」，不额外暴露参数：调用方
/// 只有 home_shell 一处，多一个参数只会多一个可能传错的地方。
class FxBottomNav extends StatelessWidget {
  const FxBottomNav({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.style = FxNavStyle.flat,
  });

  final List<FxNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;
  final FxNavStyle style;

  /// 整条的高度。
  static const double barHeight = 62;

  /// 悬浮条与屏幕边缘、以及与圆形主按钮之间的间距。
  static const double outerMargin = 12;

  /// 胶囊圆角 = 高度的一半。
  static const double radius = barHeight / 2;

  /// 相邻玻璃之间小于这个距离就会融合（见 [LiquidGlassBlendGroup]）。
  /// 取值比 [outerMargin] 小，所以静止时胶囊和圆按钮是分开的两块。
  static const double blend = 5;

  /// 悬浮条占屏宽的比例。铺满整屏时五格会被拉成一条横贯的长带，观感散；
  /// 收成居中的一段，左右留白交给页面背景。
  ///
  /// 这里按**比例**而不是写死像素：手机逻辑宽度普遍只有 360~430，
  /// 写 360 就等于满宽（踩过），写死一个更小的值又会在平板上缩成一条小岛。
  static const double widthFactor = 0.80;

  /// 再宽也不超过这个值，免得平板上被拉回一条长带。
  static const double maxBarWidth = 420;

  static double _barWidth(BuildContext context) {
    final double w = MediaQuery.sizeOf(context).width;
    final double avail = w - 2 * outerMargin;
    final double target = w * widthFactor;
    return target < avail ? (target < maxBarWidth ? target : maxBarWidth) : avail;
  }

  /// 被拎出来做圆形主按钮的那一项的下标；-1 表示没有。
  int get _accentIndex =>
      style == FxNavStyle.liquid && items.length >= 5 && items.length.isOdd
      ? items.length ~/ 2
      : -1;

  @override
  Widget build(BuildContext context) {
    return switch (style) {
      FxNavStyle.flat => _buildFlat(context),
      FxNavStyle.glass => _buildGlass(context),
      FxNavStyle.liquid => _buildLiquid(context),
    };
  }

  // ------------------------------------------------------ 不透明胶囊（兜底）
  //
  // 这里原来是「贴边、满宽、顶上一条分割线」的经典安卓底栏。用户明确
  // 要求统一（m04050）：「mumu 横屏是白色胶囊，竖屏是横线分割，手机里是
  // 主题色的胶囊，我希望所有情况都是 mumu 横屏的样式」。
  //
  // 所以兜底形态也必须是**居中胶囊**：不可见时只是少了折射，轮廓、
  // 位置、圆角与玻璃版完全一致，用户不会在关掉玻璃后突然看到一个
  // 另一个模样的导航栏。分割线随之删掉 —— 悬浮胶囊本来就不该有它。

  Widget _buildFlat(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    // 不开玻璃时是**整条铺满屏幕底边**的常规导航栏（用户 m06510：「导航栏在
    // 不是 liquid glass 的时候做成底部一整条铺开，而不是一个底部的胶囊」）。
    // 之前为了「关掉玻璃也别换一个模样」沿用了居中胶囊，但那样下半屏两侧会
    // 空出两截，看着像浮起来的工具栏，不像系统导航栏。玻璃态才需要胶囊，
    // 不透明态就该老老实实贴边。
    return Container(
      height: barHeight,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < items.length; i++)
            Expanded(
              child: _NavCell(
                item: items[i],
                selected: i == index,
                style: style,
                onTap: () => onChanged(i),
              ),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------- 桌面端：自写 BackdropFilter

  Widget _buildGlass(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final BorderRadius br = BorderRadius.circular(radius);

    return Padding(
      padding: const EdgeInsets.fromLTRB(outerMargin, 0, outerMargin, 8),
      child: SizedBox(
        height: barHeight,
        child: DecoratedBox(
          // 阴影画在玻璃**外面**：放进 FxGlass 的 decoration 会被 ClipRect 裁掉。
          decoration: BoxDecoration(
            borderRadius: br,
            boxShadow: _shadows(dark),
          ),
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: FxGlass(
                  borderRadius: br,
                  blurSigma: 26,
                  child: Row(
                    children: <Widget>[
                      for (int i = 0; i < items.length; i++)
                        Expanded(
                          child: _NavCell(
                            item: items[i],
                            selected: i == index,
                            style: style,
                            onTap: () => onChanged(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // 玻璃顶部反光，压在内容之上、不拦手势。
              Positioned.fill(child: FxGlass.sheen(dark: dark, radius: br)),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------- 手机端：liquid_glass_renderer

  Widget _buildLiquid(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final int accent = _accentIndex;
    final double barW = _barWidth(context);
    // 胶囊本体能用的宽度 = 整条宽度 - 圆形主按钮 - 两者间距。
    final double capW = barW - (accent >= 0 ? barHeight + outerMargin : 0);

    return Padding(
      padding: const EdgeInsets.fromLTRB(outerMargin, 0, outerMargin, 8),
      // 这里**不能**用 Center：Scaffold 给 bottomNavigationBar 的高度约束是
      // 「0 到整屏」的宽松约束，而 Center（Align）在高度有上界、又没给
      // heightFactor 时会撑满整个上界 —— 结果整条导航栏被推到屏幕垂直中间
      // （踩过）。Row 的高度只等于子项高度，横向再用 mainAxisAlignment
      // 居中，才是「贴底 + 水平居中」。
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: barW),
            // LiquidGlassCapture：让**选中胶囊能折射导航栏本体**。
            //
            // 胶囊是一块「浮在玻璃条上的玻璃」（glass on glass）。没有
            // capture 时它虽然自己单独采一次背板，但那一次采样要复制整屏
            // 像素，而且采到的是「玻璃条画出来之前的原始背板」—— 胶囊底下
            // 那条白色玻璃条、高光和它的边缘全都不在采样里，于是胶囊只折射
            // 页面背景，看起来就像一块贴在导航栏上的色片。
            //
            // 包上 capture 之后：背板只复制**玻璃实际覆盖的那一小块**，且
            // 内外两层 LiquidGlassLayer 共用这一份拷贝；内层（胶囊）采到的
            // 就是外层（导航栏）已经画好的玻璃 —— 导航栏的轮廓和内容会被
            // 胶囊的边缘折射弯折，这才像 iOS 26 的 tab indicator。
            child: LiquidGlassCapture(
              // bleed 必须自己给：capture 默认按「玻璃的布局盒 + 模糊/折射/
              // 投影的伸出量」算范围，但选中胶囊外面还套了一层
              // AnimatedScale（拖动时 1.18），**变换后的像素不在布局盒里**。
              // 不给 bleed 的话，拖动时探出导航条的那一圈会被 capture 裁掉，
              // 边缘的折射直接消失。给足上下 44 / 左右 24 的余量。
              bleed: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
              child: LiquidGlassLayer(
                settings: LiquidGlassSettings.ios27Regular(
                  brightness: dark ? Brightness.dark : Brightness.light,
                ),
                child: LiquidGlassBlendGroup(
                  blend: blend,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        // 玻璃只做**背景**，选中块和图标都画在它上面一层。
                        //
                        // 之前把 _LiquidBar 整个塞进 LiquidGlass.grouped 里当
                        // child，结果那块选中胶囊被玻璃形状裁掉 —— 用户要的
                        // 「拖动时略微放大、超过导航栏」永远做不出来。现在拆成
                        // 两层：下面一层是玻璃本身（只有形状和投影），上面一层
                        // 是 _LiquidBar（透明的，只画选中块和图标）。Stack 设
                        // Clip.none，选中块就能真的探出导航条。
                        child: SizedBox(
                          height: barHeight,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: <Widget>[
                              Positioned.fill(
                                child: LiquidGlass.grouped(
                                  shape: const LiquidRoundedSuperellipse(
                                    borderRadius: radius,
                                  ),
                                  shadows: _shadowsOf(dark),
                                  child: const SizedBox.expand(),
                                ),
                              ),
                              Positioned.fill(
                                child: _LiquidBar(
                                  items: items,
                                  index: index,
                                  onChanged: onChanged,
                                  dark: dark,
                                  width: capW,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (accent >= 0) ...<Widget>[
                        const SizedBox(width: outerMargin),
                        _AccentButton(
                          item: items[accent],
                          selected: accent == index,
                          dark: dark,
                          onTap: () => onChanged(accent),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<BoxShadow> _shadows(bool dark) => _shadowsOf(dark);

  /// 玻璃块的投影。真玻璃和 BackdropFilter 玻璃共用同一组数值，
  /// 免得两种形态浮起来的高度看起来不是同一个高度。
  static List<BoxShadow> _shadowsOf(bool dark) => <BoxShadow>[
    BoxShadow(
      color: Colors.black.withValues(alpha: dark ? 0.42 : 0.12),
      blurRadius: 24,
      offset: const Offset(0, 8),
    ),
  ];
}

/// 胶囊内部：一排图标文字 + 一个**可以拖动的白色玻璃选中块**。
///
/// ## 为什么选中块是单独一层，而不是每格自己画底
///
/// 每格自己画底的实现（1.2.6 及以前）只能做到「瞬间跳过去」，做不出连续的
/// 位移。要模仿 iOS 26 Liquid Glass 那套手感，选中指示器必须是**一个**
/// 可以连续移动的实体：它有自己的位置（浮点，不是整数槽位）、自己的宽度
/// （拖动时被拉长）、以及松手后的回弹动画。
///
/// ## 为什么这块高亮用实体色而不是再嵌一层 LiquidGlass
///
/// 已经在一层 `LiquidGlass.grouped` 里面了。再嵌一层 `LiquidGlass` 会各自
/// 采样各自的背板，两块半透明玻璃叠在一起会互相吃掉对方的颜色，边缘还会
/// 出现一圈怪异的双重描边。iOS 上选中的 tab 本来也是一块**偏白的实色
/// 玻璃片**，不是第二块折射玻璃。所以这里用「白色渐变 + 一点描边 + 极淡
/// 投影」来做出「玻璃片浮在玻璃上」的层次，视觉等价而稳定。
class _LiquidBar extends StatefulWidget {
  const _LiquidBar({
    required this.items,
    required this.index,
    required this.onChanged,
    required this.dark,
    required this.width,
  });

  final List<FxNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;
  final bool dark;

  /// 胶囊本体的宽度（不含右侧圆按钮），用来算每格的宽度。
  final double width;

  @override
  State<_LiquidBar> createState() => _LiquidBarState();
}

class _LiquidBarState extends State<_LiquidBar>
    with SingleTickerProviderStateMixin {
  /// 选中块的尺寸。
  ///
  /// 不能写死一个小数：第一版写了 56×28，在 62 高的导航条里
  /// 只剩一小块，看上去比导航条本身还小，不像「磁玻璃浮起来的选中态」。
  /// 现在宽度跟单元格走（每格留 10px 间隙），高度吃到导航条
  /// 高度减 16 的余量，这才像 App Store 那种「整个格子被一块玻璃托住」。
  static const double _pillMaxW = 104;
  static const double _pillSideGap = 6;
  /// 静止时的高度。比导航条矮一圈，露出上下两条透光的缝。
  double get _pillH => FxBottomNav.barHeight - 8;

  /// 被按住拖动时的高度：几乎顶满整条导航胶囊。
  ///
  /// 配合 [build] 里 `AnimatedScale(scale: 1.18)` 和 `Clip.none` 的 Stack，
  /// 拿起来的时候它会**真的探出导航条的上边界**，松手回落到原来的大小 ——
  /// 就是用户要的「拖动时略微放大，超过导航栏，然后再缩小」。
  double get _pillHBig => FxBottomNav.barHeight - 2;

  /// 拖动时选块最多被拉长多少像素。拉得更长会盖住旁边的图标。
  static const double _maxStretch = 26;

  /// 拖动位移到拉伸量的换算系数。0.22 ≈ 手指移动 100px 拉长约 22px，
  /// 手感上「跟得上但不夸张」。
  static const double _stretchFactor = 0.22;

  int get _accent => widget.items.length >= 5 && widget.items.length.isOdd
      ? widget.items.length ~/ 2
      : -1;

  /// 胶囊里实际显示的项（按显示顺序）。被拎出去做主按钮的那项不在里面。
  List<int> get _slots => <int>[
    for (int i = 0; i < widget.items.length; i++)
      if (i != _accent) i,
  ];

  late final AnimationController _anim;

  /// 当前选中块所在的浮点槽位（0 .. slots.length-1）。拖动时是小数。
  double _pos = 0;

  /// 当前横向拉伸量，正负表示往哪边被拉长。
  double _stretch = 0;

  bool _dragging = false;
  double _dragStartPos = 0;
  double _dragStartX = 0;

  /// 回弹动画进行中的取值来源，以及它结束时应把拉伸量归零的起点。
  Animation<double>? _snap;
  double _snapStretchFrom = 0;

  int _slotOf(int globalIndex) {
    final int s = _slots.indexOf(globalIndex);
    return s < 0 ? 0 : s;
  }

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(vsync: this, duration: FxMotion.medium)
      ..addListener(_tick);
    _pos = _slotOf(widget.index).toDouble();
  }

  @override
  void dispose() {
    _anim.removeListener(_tick);
    _anim.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _LiquidBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部切 tab（点击、键盘、返回键）时把选中块滑过去。
    // 正在拖动时不要打断：那一帧 _pos 归手指管。
    if (!_dragging && oldWidget.index != widget.index) {
      _snapTo(_slotOf(widget.index));
    }
  }

  void _tick() {
    final Animation<double>? a = _snap;
    if (a == null) return;
    setState(() {
      _pos = a.value;
      // 回弹过程中把拉伸量线性收回 0，看起来像液体自己缩回去。
      _stretch = _snapStretchFrom * (1 - _anim.value);
    });
  }

  void _snapTo(int slot, {bool animate = true}) {
    final double to = slot.toDouble();
    if (!animate || (_pos - to).abs() < 0.0001) {
      _anim.stop();
      setState(() {
        _pos = to;
        _stretch = 0;
      });
      return;
    }
    _snapStretchFrom = _stretch;
    _snap = Tween<double>(begin: _pos, end: to).animate(
      CurvedAnimation(parent: _anim, curve: FxMotion.pop),
    );
    _anim.forward(from: 0);
  }

  double get _cellW => _slots.isEmpty ? widget.width : widget.width / _slots.length;

  void _onDragStart(DragStartDetails d) {
    _anim.stop();
    _snap = null;
    _dragging = true;
    _dragStartPos = _pos;
    _dragStartX = d.localPosition.dx;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final double dx = d.localPosition.dx - _dragStartX;
    final int last = _slots.length - 1;
    setState(() {
      _pos = (_dragStartPos + dx / _cellW).clamp(0.0, last.toDouble());
      _stretch = (dx * _stretchFactor).clamp(-_maxStretch, _maxStretch);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    _dragging = false;
    final int last = _slots.length - 1;
    final int target = _pos.round().clamp(0, last);
    _snapTo(target);
    final int global = _slots[target];
    if (global != widget.index) widget.onChanged(global);
  }

  @override
  Widget build(BuildContext context) {
    final List<int> slots = _slots;
    final double cellW = _cellW;
    // 拉长时保持选中块**的中心**贴在当前位置上，这样它看起来是「从中间
    // 被抻开」，而不是「一边固定、另一边伸长」——后者像进度条不像液体。
    final double baseW = (cellW - _pillSideGap).clamp(52.0, _pillMaxW);
    final double pillW = baseW + _stretch.abs();
    final double pillCenter = (_pos + 0.5) * cellW;
    final double pillLeft = pillCenter - pillW / 2;
    // 按住时整块玻璃涨大一圈，松手回落 —— 用户要的「拖动时放大再缩小」。
    final double ph = _dragging ? _pillHBig : _pillH;

    return SizedBox(
      height: FxBottomNav.barHeight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        // 不裁：拖动时选中块要能探出上下边缘，才像「被手指拎起来的
        // 一块玻璃」，而不是被塞在格子里的一个色块。
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            // 选中块垫在图标下面：图标压在玻璃片上才有「浮起来」的层次。
            Positioned(
              left: pillLeft,
              top: (FxBottomNav.barHeight - ph) / 2,
              width: pillW,
              height: ph,
              child: AnimatedScale(
                // 拖动时整块放大到 1.18，纵向再额外撑出去一点 ——
                // 让它真的越出导航条的上边界（Stack 是 Clip.none）。
                scale: _dragging ? 1.18 : 1.0,
                duration: FxMotion.micro,
                curve: FxMotion.enter,
                child: _SelectionPill(dark: widget.dark, dragging: _dragging),
              ),
            ),
            Row(
              children: <Widget>[
                for (int i = 0; i < slots.length; i++)
                  Expanded(
                    child: _NavCell(
                      item: widget.items[slots[i]],
                      selected: slots[i] == widget.index,
                      style: FxNavStyle.liquid,
                      onTap: () => widget.onChanged(slots[i]),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 选中块那块白玻璃片。
class _SelectionPill extends StatelessWidget {
  const _SelectionPill({required this.dark, required this.dragging});

  final bool dark;
  final bool dragging;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    // 圆角跟导航条完全一致（用户 m07184：「圆角放到最大，和导航栏一致」）。
    // FxBottomNav.radius = barHeight/2 = 31，比选中块高度的一半还大，
    // 渲染时会自然 clamp 成标准胶囊 —— 这就是「放到最大」。
    final BorderRadius br = BorderRadius.circular(FxBottomNav.radius);
    final Color tint = cs.primary;

    // 这块**自己就是一片玻璃**，用 `withOwnLayer` 单独采一次背景 ——
    // `grouped` 会加入外层的 [LiquidGlassBlendGroup]，两块重叠时会被合并成
    // 一个轮廓，选中块的边界就没了。
    //
    // ## 为什么要包在 LiquidGlassCapture 里（用户 m07764 第 1 条）
    //
    // 「这个小胶囊对导航栏也有液态玻璃效果」。胶囊是**玻璃上的玻璃**：它要
    // 折射的不是页面背景，而是底下那条导航栏玻璃本身。包了 capture 之后
    // （见 _buildLiquid），内层采到的就是外层已经画好的导航栏 —— 导航栏的
    // 轮廓、高光、边缘都会被胶囊的折射带掰弯，像 iOS 26 的 tab indicator。
    //
    // ## 为什么黑边没了（用户 m07764 第 1 条：「把黑边消除」）
    //
    // 之前那圈黑边有三个来源，全部去掉：
    //   · contourStrength（轮廓外侧 0.75px 的暗边）→ 0；
    //   · bevelShadowStrength（边缘内投的暗影）→ 0；
    //   · 两层纯黑 BoxShadow → 换成极淡的主题色晕影。
    // 形状改由**折射 + 亮边高光**勾出来：玻璃弯折导航栏的边缘本身就是轮廓，
    // 不需要再画一圈黑线。
    return LiquidGlass.withOwnLayer(
      shape: const LiquidRoundedSuperellipse(borderRadius: FxBottomNav.radius),
      // ## 主题色（用户 m08032 第 1 条：「导航栏的选择的小胶囊要有主题色」）
      //
      // 主题色走玻璃自己的 `appearance.tint`，而不是在 child 里铺一层色片：
      // tint 参与的是玻璃的**合成**，会和折射出来的导航栏颜色按 alpha 混合，
      // 所以它读起来是「一块染了主题色的玻璃」，边缘的折射和高光都还在。
      // child 里那层色洗因此可以再淡一截，只负责把中心垫实。
      appearance: LiquidGlassAppearance(
        // 主题色只做「淡染」：浓度压到能看出染了色、但仍然透得出底下那条
        // 导航栏玻璃的程度。浓度一高，这块就从「染了色的玻璃」变成「一块
        // 实心色片」，折射和边缘高光全被糊掉，和用户要的液态玻璃背道而驰。
        tint: tint.withValues(
          alpha: dark ? (dragging ? 0.30 : 0.22) : (dragging ? 0.18 : 0.12),
        ),
      ),
      settings: LiquidGlassSettings(
        // 边缘折射带宽度：越大，弯折越往中间延伸，越像一块厚玻璃。
        refractionHeight: 20,
        // 最外一圈背景被位移的像素数。它决定「边缘把导航栏的线掰弯多少」。
        refractionAmount: dragging ? 84 : 70,
        // 小块自动把透镜缩到形状内侧，避免折射跑到中心线外。
        refractionFitsShape: true,
        // 负值让蓝色偏折更多，贴近真实玻璃；非 0 略贵，但只有一块。
        dispersion: -0.45,
        // 雾度 0：完全透明，只靠几何折射和边缘光，不糊背景。
        frost: 0,
        // 边缘高光：没有暗边之后，**亮边是唯一勾出形状的东西**，拉满。
        highlight: dragging ? 1.0 : 0.92,
        // 轮廓暗边 —— 用户明确要求消除，0 即完全去掉。
        contourStrength: 0,
        contourDirectionality: 0,
        // 边缘内投的暗影 —— 同样是黑边的来源，0。
        bevelShadowStrength: 0,
        // 只看色洗，不参与雾度曲线。浓度同样压低：appearance.tint 已经负责
        // 染色，这里再叠一层高浓度就是双倍加深。
        tintAmount: dragging ? 0.12 : 0.07,
      ),
      // 投影改成**主题色的极淡晕影**：黑投影在白玻璃上就是一圈脏黑边，
      // 换成主题色之后读起来是「玻璃片被主题色托起来」，不是黑框。
      // 浓度同样很淡 —— 晕影一浓就会在胶囊四周糊出一圈深色的边。
      shadows: <BoxShadow>[
        BoxShadow(
          color: tint.withValues(
            alpha: dark
                ? (dragging ? 0.18 : 0.12)
                : (dragging ? 0.12 : 0.07),
          ),
          blurRadius: dragging ? 16 : 12,
          offset: const Offset(0, 3),
        ),
        BoxShadow(
          color: tint.withValues(
            alpha: dark
                ? (dragging ? 0.09 : 0.06)
                : (dragging ? 0.06 : 0.035),
          ),
          blurRadius: dragging ? 30 : 22,
          offset: const Offset(0, 8),
        ),
      ],
      child: AnimatedContainer(
        duration: FxMotion.micro,
        decoration: BoxDecoration(
          borderRadius: br,
          // 主题色主要交给 appearance.tint 了，这里只剩一层很淡的色洗把中心
          // 垫实一点，免得整块玻璃中心过透、看不出「选中的是这一格」。
          color: tint.withValues(alpha: dark ? 0.06 : (dragging ? 0.06 : 0.035)),
          // 描边用**主题色**：白玻璃条上一圈同色细线，和 tint 呼应；
          // 不用黑线，所以不是黑边。线条本身也要淡，太实就成了色框。
          border: Border.all(
            color: tint.withValues(
              alpha: dark ? (dragging ? 0.40 : 0.28) : (dragging ? 0.32 : 0.20),
            ),
            width: dragging ? 1.2 : 0.8,
          ),
        ),
      ),
    );
  }
}

/// 胶囊右侧那个独立的圆形玻璃按钮，装主操作（发帖）。
class _AccentButton extends StatefulWidget {
  const _AccentButton({
    required this.item,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final FxNavItem item;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  State<_AccentButton> createState() => _AccentButtonState();
}

class _AccentButtonState extends State<_AccentButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    // 主按钮平时用主题色的实心图标，页面正处于发帖页时换成浅底高亮，
    // 免得它看起来像「一直没选中」。
    final bool on = widget.selected;

    return Semantics(
      button: true,
      selected: on,
      label: widget.item.label,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.93 : 1.0,
          duration: FxMotion.micro,
          curve: FxMotion.pop,
          child: LiquidStretch(
            child: LiquidGlass.grouped(
              shape: const LiquidOval(),
              shadows: FxBottomNav._shadowsOf(widget.dark),
              child: SizedBox.square(
                dimension: FxBottomNav.barHeight,
                child: Icon(
                  widget.item.icon,
                  size: 26,
                  color: on ? cs.onPrimary : cs.primary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavCell extends StatefulWidget {
  const _NavCell({
    required this.item,
    required this.selected,
    required this.style,
    required this.onTap,
  });

  final FxNavItem item;
  final bool selected;
  final FxNavStyle style;
  final VoidCallback onTap;

  @override
  State<_NavCell> createState() => _NavCellState();
}

class _NavCellState extends State<_NavCell> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;
    final bool onGlass = widget.style != FxNavStyle.flat;

    // [FxNavStyle.liquid] 的选中底由父级那块可拖动的白玻璃片负责
    // （见 [_LiquidBar]），这里不能再画一层，否则会看到两块叠在一起的
    // 白色圆角块。
    final bool ownSelection = widget.style != FxNavStyle.liquid;

    // 选中项：图标与文字用主题色，但**底下的圆角块保持中性白玻璃**，
    // 不填主题色。
    //
    // 这条是用户明确要求的（m04050）：「mumu 横屏是白色胶囊，手机里是
    // 主题色的胶囊，我希望所有情况都是 mumu 横屏的样式」。之前的实现把
    // 选中格填成 primary 的 14%/22% 淡色块 + primary 描边，在玻璃上会
    // 叠成一片明显的彩色斑，而且和网页背景色互相影响 —— 同一个包在不同
    // 设备/主题色下看起来完全不是同一个控件。
    //
    // 现在的分工：白色玻璃底负责「选中了哪一格」，主题色只负责「它的
    // 图标和字」——也就是 App Store 那套观感的做法。这样任何设备、任何
    // 主题色、任何宽高比下，胶囊本体都是同一个白色玻璃。
    final Color fg = widget.selected ? cs.primary : cs.onSurfaceVariant;

    // 玻璃上的水波会被半透明底糊成一片脏色，所以玻璃形态只做缩放反馈，
    // 纯色条形态保留 InkWell。
    final Widget body = AnimatedScale(
      scale: _down ? 0.94 : 1.0,
      duration: FxMotion.micro,
      curve: FxMotion.pop,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          AnimatedContainer(
            duration: FxMotion.fast,
            curve: FxMotion.enter,
            width: 56,
            height: 28,
            decoration: BoxDecoration(
              // 选中态一律用**中性白玻璃**，不掺主题色 —— 见上面 fg 的注释。
              // 深色主题下白色会显得刺眼，所以换成「比胶囊底稍亮一点的白」，
              // 保持「浮起一层」的层次但不抢戏。
              color: ownSelection && widget.selected
                  ? (onGlass
                        ? Colors.white.withValues(alpha: dark ? 0.14 : 0.52)
                        : cs.secondaryContainer)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: ownSelection && onGlass && widget.selected
                  ? Border.all(
                      color: Colors.white.withValues(alpha: dark ? 0.20 : 0.78),
                    )
                  : null,
            ),
            child: AnimatedScale(
              scale: widget.selected ? 1.0 : 0.92,
              duration: FxMotion.fast,
              curve: FxMotion.pop,
              child: Icon(widget.item.icon, size: 22, color: fg),
            ),
          ),
          const SizedBox(height: 2),
          AnimatedDefaultTextStyle(
            duration: FxMotion.fast,
            curve: FxMotion.enter,
            style: TextStyle(
              fontSize: 11,
              color: fg,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
            ),
            child: Text(widget.item.label, maxLines: 1),
          ),
        ],
      ),
    );

    if (onGlass) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: Semantics(
          button: true,
          selected: widget.selected,
          label: widget.item.label,
          child: body,
        ),
      );
    }

    return InkWell(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      child: body,
    );
  }
}

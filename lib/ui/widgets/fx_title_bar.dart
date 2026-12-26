import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 与 `windows/runner/flutter_window.cpp` 里注册的通道名一致。
///
/// 这几个常量必须和 C++ 侧**完全对齐**，否则看起来只是「按钮点了没反应」：
/// C++ 用 `TitleBarHeight()` 决定哪一段算标题栏（返回 HTCAPTION），
/// Flutter 用同一个高度排版，两边差 1px 就会出现「视觉上是标题栏、
/// 鼠标却是客户区」的缝。
const String kWindowChannel = 'com.fxlovewall.app/window';

/// 桌面上没问题、移动端不存在这个通道 —— 但本文件只在桌面端被构建。
const double kFxTitleBarHeight = 44;

/// 单个窗口按钮的宽度（最小化 / 最大化 / 关闭）。
const double kFxCaptionButtonWidth = 46;

/// 三个按钮占的总宽度，C++ 侧 `kCaptionButtonsWidth = 46*3+4 = 142`。
const double kFxCaptionButtonsWidth = kFxCaptionButtonWidth * 3 + 4;

/// 自绘标题栏（Windows 无边框模式专用）。
///
/// 为什么要有这个文件：Windows 原生的标题栏由 DWM 用**系统强调色**着色，
/// 本机 `ColorizationColor` 是蓝紫色，于是应用顶部永远横着一条和界面完全
/// 无关的蓝条（用户截图反馈过两次）。要做出微信电脑版那种「一条浅色带把
/// 左侧导航和窗口按钮连成一片」的观感，只能去掉原生边框自己画：
///
/// * C++ 侧（`win32_window.cpp`）用 `WS_POPUP | WS_THICKFRAME` 保留
///   投影 / Aero Snap / 双击最大化，再用 `WM_NCCALCSIZE` 把边框裁掉；
/// * 这一层负责画，并把「拖动 / 缩放 / 最大化 / 关闭」翻译成通道调用。
///
/// 布局刻意分三段，与 C++ 的 `WM_NCHITTEST` 一一对应：
///   1. 左侧 [railWidth] 宽 —— 品牌区，和下方侧边栏同色同宽，视觉上是一列；
///   2. 中间 —— 纯拖动区（`startDrag`）；
///   3. 右侧 [kFxCaptionButtonsWidth] —— 三个窗口按钮，C++ 对这一段返回
///      `HTCLIENT` 而不是 `HTCAPTION`，否则系统会把点击当成为拖动而吞掉。
class FxTitleBar extends StatefulWidget {
  const FxTitleBar({
    super.key,
    required this.railWidth,
    required this.title,
    this.railCollapsed = false,
    this.onToggleRail,
  });

  /// 左侧品牌区的宽度 —— 必须等于当前侧栏宽度，融合才不会错位。
  final double railWidth;
  final String title;
  final bool railCollapsed;
  final VoidCallback? onToggleRail;

  @override
  State<FxTitleBar> createState() => _FxTitleBarState();
}

class _FxTitleBarState extends State<FxTitleBar> {
  static const MethodChannel _ch = MethodChannel(kWindowChannel);

  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    _ch.setMethodCallHandler(_onNative);
    _syncMaximized();
  }

  @override
  void dispose() {
    _ch.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _onNative(MethodCall call) async {
    if (call.method == 'windowStateChanged') {
      final Object? args = call.arguments;
      bool? maxed;
      if (args is Map) {
        final Object? v = args['maximized'];
        if (v is bool) maxed = v;
      }
      if (maxed != null && mounted && maxed != _maximized) {
        setState(() => _maximized = maxed!);
      }
    }
  }

  Future<void> _syncMaximized() async {
    try {
      final bool? v = await _ch.invokeMethod<bool>('isMaximized');
      if (mounted && v != null) setState(() => _maximized = v);
    } on MissingPluginException {
      // 非 Windows（或通道未注册）时静默忽略：标题栏只在桌面端构建，
      // 但 widget test 里没有原生侧，不能让测试崩。
    } on PlatformException {
      // 同上。
    }
  }

  void _call(String method, [Object? arg]) {
    // 不 await：`startDrag` 会进入系统的非客户区拖动循环，要等到鼠标松开
    // 才返回。等它会让整个 Dart 事件循环卡住。
    _ch.invokeMethod<void>(method, arg).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool dark = Theme.of(context).brightness == Brightness.dark;

    return SizedBox(
      height: kFxTitleBarHeight,
      child: Row(
        children: <Widget>[
          // ---- 1. 品牌区：宽度跟侧栏走，让它和下面的导航连成一列 ----
          SizedBox(
            width: widget.railWidth,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                widget.railCollapsed ? 0 : 12,
                0,
                widget.railCollapsed ? 0 : 8,
                0,
              ),
              child: widget.railCollapsed
                  ? Center(
                      child: _RoundIconButton(
                        icon: Icons.menu,
                        tooltip: '展开侧边栏',
                        onTap: widget.onToggleRail,
                      ),
                    )
                  : Row(
                      children: <Widget>[
                        _BrandMark(dark: dark, size: 24),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textHeightBehavior: const TextHeightBehavior(
                              applyHeightToFirstAscent: false,
                              applyHeightToLastDescent: false,
                            ),
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.0,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.1,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _RoundIconButton(
                          icon: Icons.menu_open,
                          tooltip: '收起侧边栏',
                          onTap: widget.onToggleRail,
                        ),
                      ],
                    ),
            ),
          ),
          // ---- 2. 拖动区 ----
          Expanded(child: _DragArea(onDrag: () => _call('startDrag'))),
          // ---- 3. 窗口按钮 ----
          SizedBox(
            width: kFxCaptionButtonsWidth,
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  _CaptionButton(
                    glyph: _CaptionGlyph.minimize,
                    tooltip: '最小化',
                    onTap: () => _call('minimize'),
                  ),
                  _CaptionButton(
                    glyph: _maximized
                        ? _CaptionGlyph.restore
                        : _CaptionGlyph.maximize,
                    tooltip: _maximized ? '向下还原' : '最大化',
                    onTap: () {
                      _call('toggleMaximize');
                      // 这里不立刻翻状态：C++ 收不到最大化时（比如窗口被
                      // 系统拒绝）会立刻回发 windowStateChanged 纠正。
                    },
                  ),
                  _CaptionButton(
                    glyph: _CaptionGlyph.close,
                    tooltip: '关闭',
                    close: true,
                    onTap: () => _call('close'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 纯拖动区：鼠标按下即调用 `startDrag`，把控制权交给系统的非客户区
/// 拖动循环 —— 这样 Aero Snap（拖到屏幕边缘贴边）和双击最大化都是
/// Windows 原生的行为，不用自己模拟。
class _DragArea extends StatelessWidget {
  const _DragArea({required this.onDrag});

  final VoidCallback onDrag;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (PointerDownEvent e) {
        if (e.buttons == kPrimaryButton) onDrag();
      },
      child: const SizedBox.expand(),
    );
  }
}

/// 无边框窗口的缩放边。
///
/// ## 为什么必须有这一层
///
/// 窗口保留了 `WS_THICKFRAME`，按理会由系统在窗口边缘做
/// `WM_NCHITTEST`。但 Flutter 的渲染视图是铺满整个客户区的
/// **子窗口**，鼠标进到窗口边缘时命中的是那个子窗口，不是顶层窗口
/// —— 顶层窗口的 `WM_NCHITTEST` 根本不会触发。结果就是：窗口四边
/// 完全拖不动，用户只能靠最大化按钮。
///
/// 所以反过来做：Flutter 在四周铺一圈**隐形**的手柄，指针一按下就
/// 自己算窗口矩形并逐帧推给原生侧（`setBounds`）。
///
/// ## 为什么不用 `SC_SIZE`
///
/// 那条路要走 Windows 自己的模态消息循环，鼠标必须由系统
/// 真实捕获 —— 在合成输入、某些远程桌面场景下它拿不到鼠标状态，
/// 会立刻结束、窗口纹丝不动（实测就是这个后果）。逐帧推
/// 矩形是纯计算，行为完全确定，也不依赖系统捕获。
///
/// ## 为什么是 6 而不是 4
///
/// 太窄（&lt;=4）在高 DPI 屏上会因为命中容差而在某些位置漏掉；
/// 太宽（&gt;=10）会和卡片边缘的圆角视觉冲突。6 是微信电脑版
/// 和 VS Code 同一量级的手感。
class FxWindowResizeBorder extends StatefulWidget {
  const FxWindowResizeBorder({
    super.key,
    required this.child,
    this.thickness = 6,
    this.corner = 16,
  });

  final Widget child;

  /// 四边隐形触条的逻辑像素宽度。
  final double thickness;

  /// 四角隐形方块（对角缩放）的逻辑像素边长。
  final double corner;

  @override
  State<FxWindowResizeBorder> createState() => _FxWindowResizeBorderState();
}

class _FxWindowResizeBorderState extends State<FxWindowResizeBorder> {
  static const MethodChannel _ch = MethodChannel(kWindowChannel);

  /// 当前拖拽的方向位掩码：1=左 2=上 4=右 8=下。
  int _edges = 0;

  /// 拖拽起始时的窗口矩形（物理像素）。
  Rect? _startRect;

  /// 拖拽起始时光标的**屏幕**坐标（物理像素）。
  Offset? _startCursor;

  /// 已经推给系统的当前窗口矩形。
  ///
  /// 为什么要记它：拖左边或上边时，窗口跟着光标走 —— 光标在
  /// 窗口内的**局部坐标几乎不变**。如果拿局部坐标算增量，第二帧开始
  /// delta 就恒为 0，窗口卡住不动。所以必须用
  /// 「当前窗口原点 + 局部坐标」反推出屏幕坐标。
  double _curLeft = 0;
  double _curTop = 0;

  /// 窗口最小尺寸（逻辑像素），与 C++ `WM_GETMINMAXINFO` 的
  /// 640x520 保持一致，否则 Dart 会先把窗口拖到更小再被系统
  /// 强行拉回，手感会「卡一下」。
  static const double _minWidth = 640;
  static const double _minHeight = 520;

  Future<void> _beginDrag(PointerDownEvent e) async {
    if (e.buttons != kPrimaryButton) return;
    // 必须在 await 之前取：await 之后本 State 可能已经不在树上，
    // 那时再读 context 是未定义行为（lint 也会拦）。
    final double scale = MediaQuery.devicePixelRatioOf(context);
    try {
      final List<Object?>? b =
          await _ch.invokeMethod<List<Object?>>('getBounds');
      if (!mounted || b == null || b.length < 4) return;
      final Rect r = Rect.fromLTWH(
        (b[0] as num).toDouble(),
        (b[1] as num).toDouble(),
        (b[2] as num).toDouble(),
        (b[3] as num).toDouble(),
      );
      setState(() {
        _startRect = r;
        _curLeft = r.left;
        _curTop = r.top;
        _startCursor = Offset(
          r.left + e.position.dx * scale,
          r.top + e.position.dy * scale,
        );
      });
    } on MissingPluginException {
      // 非 Windows / 无原生侧：静默忽略。
    } on PlatformException {
      // 同上。
    }
  }

  void _updateDrag(PointerMoveEvent e) {
    final Rect? r0 = _startRect;
    final Offset? c0 = _startCursor;
    if (r0 == null || c0 == null || _edges == 0) return;

    final double scale = MediaQuery.devicePixelRatioOf(context);
    // 屏幕坐标 = 当前窗口原点 + 局部坐标×dpr
    final Offset cursor = Offset(
      _curLeft + e.position.dx * scale,
      _curTop + e.position.dy * scale,
    );
    final double dx = cursor.dx - c0.dx;
    final double dy = cursor.dy - c0.dy;

    double left = r0.left;
    double top = r0.top;
    double width = r0.width;
    double height = r0.height;

    final double minW = _minWidth * scale;
    final double minH = _minHeight * scale;

    if ((_edges & 1) != 0) {
      // 左边：改 left 同时改宽度，右边固定。
      final double newLeft = r0.left + dx;
      if (r0.right - newLeft >= minW) {
        left = newLeft;
        width = r0.right - newLeft;
      }
    } else if ((_edges & 4) != 0) {
      width = r0.width + dx;
      if (width < minW) width = minW;
    }

    if ((_edges & 2) != 0) {
      final double newTop = r0.top + dy;
      if (r0.bottom - newTop >= minH) {
        top = newTop;
        height = r0.bottom - newTop;
      }
    } else if ((_edges & 8) != 0) {
      height = r0.height + dy;
      if (height < minH) height = minH;
    }


    _curLeft = left;
    _curTop = top;

    _ch.invokeMethod<void>('setBounds', <String, Object>{
      'left': left.round(),
      'top': top.round(),
      'width': width.round(),
      'height': height.round(),
    }).catchError((Object _) {});
  }

  void _endDrag() {
    _startRect = null;
    _startCursor = null;
  }

  Widget _zone({required MouseCursor cursor, required int edges}) {
    return MouseRegion(
      cursor: cursor,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (PointerDownEvent e) {
          _edges = edges;
          _beginDrag(e);
        },
        onPointerMove: _updateDrag,
        onPointerUp: (PointerUpEvent _) => _endDrag(),
        onPointerCancel: (PointerCancelEvent _) => _endDrag(),
        child: const SizedBox.expand(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const double t = 6;
    const double c = 16;
    return Stack(
      children: <Widget>[
        Positioned.fill(child: widget.child),

        // 四边
        Positioned(
          left: c,
          right: c,
          top: 0,
          height: t,
          child: _zone(cursor: SystemMouseCursors.resizeUp, edges: 2),
        ),
        Positioned(
          left: c,
          right: c,
          bottom: 0,
          height: t,
          child: _zone(cursor: SystemMouseCursors.resizeDown, edges: 8),
        ),
        Positioned(
          top: c,
          bottom: c,
          left: 0,
          width: t,
          child: _zone(cursor: SystemMouseCursors.resizeLeft, edges: 1),
        ),
        Positioned(
          top: c,
          bottom: c,
          right: 0,
          width: t,
          child: _zone(cursor: SystemMouseCursors.resizeRight, edges: 4),
        ),

        // 四角（盖在边条之上，所以后加）
        Positioned(
          left: 0,
          top: 0,
          width: c,
          height: c,
          child: _zone(cursor: SystemMouseCursors.resizeUpLeft, edges: 1 | 2),
        ),
        Positioned(
          right: 0,
          top: 0,
          width: c,
          height: c,
          child: _zone(cursor: SystemMouseCursors.resizeUpRight, edges: 4 | 2),
        ),
        Positioned(
          left: 0,
          bottom: 0,
          width: c,
          height: c,
          child: _zone(cursor: SystemMouseCursors.resizeDownLeft, edges: 1 | 8),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          width: c,
          height: c,
          child: _zone(cursor: SystemMouseCursors.resizeDownRight, edges: 4 | 8),
        ),
      ],
    );
  }
}

class _RoundIconButton extends StatefulWidget {
  const _RoundIconButton({
    required this.icon,
    required this.tooltip,
    this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_RoundIconButton> createState() => _RoundIconButtonState();
}

class _RoundIconButtonState extends State<_RoundIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? cs.onSurface.withValues(alpha: 0.07)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              widget.icon,
              size: 15,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// 三个窗口按钮独立成一块，供**没有自绘标题栏**的全屏原生页复用
/// （登录 / 注册页）。没有它，用户进了登录页就关不掉也最小化不了窗口。
class FxWindowButtons extends StatefulWidget {
  const FxWindowButtons({super.key});

  @override
  State<FxWindowButtons> createState() => _FxWindowButtonsState();
}

class _FxWindowButtonsState extends State<FxWindowButtons> {
  static const MethodChannel _ch = MethodChannel(kWindowChannel);
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  Future<void> _sync() async {
    try {
      final bool? v = await _ch.invokeMethod<bool>('isMaximized');
      if (mounted && v != null && v != _maximized) {
        setState(() => _maximized = v);
      }
    } on MissingPluginException {
      // 非 Windows（或测试环境）：没有原生侧，保持默认状态即可。
    } on PlatformException {
      // 同上。
    }
  }

  void _call(String method) {
    _ch.invokeMethod<void>(method).catchError((Object _) {});
    // 最大化状态由 C++ 生效后回发，这里只补一次读取兜底。
    Future<void>.delayed(const Duration(milliseconds: 120), _sync);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _CaptionButton(
          glyph: _CaptionGlyph.minimize,
          tooltip: '最小化',
          onTap: () => _call('minimize'),
        ),
        _CaptionButton(
          glyph: _maximized ? _CaptionGlyph.restore : _CaptionGlyph.maximize,
          tooltip: _maximized ? '向下还原' : '最大化',
          onTap: () => _call('toggleMaximize'),
        ),
        _CaptionButton(
          glyph: _CaptionGlyph.close,
          tooltip: '关闭',
          close: true,
          onTap: () => _call('close'),
        ),
      ],
    );
  }
}

/// 三个窗口按钮的图形。
///
/// **为什么不用 `Icons.remove` / `Icons.crop_square` / `Icons.close`：**
/// 前两个在 Material 的图标字体里是细线描边，而 `_CaptionButton` 的底色是
/// 纯白；实测截图里只剩关闭的 × 能看见，最小化那条横线和最大化的方框
/// 在 1px 描边下几乎和背景同色（对比度不足 1.5:1），远看就像少了两个按钮。
/// 自绘可以精确控制线宽与像素对齐：Windows 自己的窗口按钮也是这么画的。
enum _CaptionGlyph { minimize, maximize, restore, close }

/// 按 Windows 的度量手绘窗口按钮图形：在 10×10 的逻辑格子里画，
/// 线宽 1 逻辑像素、坐标对齐到半像素（0.5 偏移）以避免 1px 线被摊成 2px 灰。
class _CaptionPainter extends CustomPainter {
  const _CaptionPainter({required this.glyph, required this.color});

  final _CaptionGlyph glyph;
  final Color color;

  /// 图形占 9 逻辑像素宽高。选 9 而不是 10 是为了让「中心对齐半像素后
  /// 左右边缘都落在整数上」：9 + 两侧各 1.5 的余量 = 12 的画布，
  /// 描边居中于 1.5 / 10.5 时正好覆盖整像素 1..11，1px 线不会摊成灰。
  static const double _box = 9;

  /// 画布比图形大 3px：描边是**居中**在路径上的，不留余量时贴边的
  /// 半像素会被裁掉（实测最大化的方框只剩两条竖线，上下横线整条消失）。
  static const double _canvas = _box + 3;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..isAntiAlias = false;

    // 把 9×9 的格子居中到画布，再对齐半像素（整数 + 0.5）
    final double ox = ((size.width - _box) / 2).roundToDouble() + 0.5;
    final double oy = ((size.height - _box) / 2).roundToDouble() + 0.5;
    final double ex = ox + _box;
    final double ey = oy + _box;

    switch (glyph) {
      case _CaptionGlyph.minimize:
        // 一条横线，位置与 Windows 一致：竖直居中
        canvas.drawLine(Offset(ox, (oy + ey) / 2), Offset(ex, (oy + ey) / 2), p);
        break;
      case _CaptionGlyph.maximize:
        canvas.drawRect(Rect.fromLTRB(ox, oy, ex, ey), p);
        break;
      case _CaptionGlyph.restore:
        // 还原：两个错开的方框。前框画完整，后框只画**上边和右边**两条
        // 露出部分 —— 两个完整方框在 9px 里叠起来会糊成一团（用户反馈
        // 「恢复按钮有点丑」），只留外轮廓才是 Windows 自己的画法。
        canvas.drawLine(Offset(ox + 2, oy), Offset(ex, oy), p);
        canvas.drawLine(Offset(ex, oy), Offset(ex, ey - 2), p);
        canvas.drawRect(Rect.fromLTRB(ox, oy + 2, ex - 2, ey), p);
        break;
      case _CaptionGlyph.close:
        canvas.drawLine(Offset(ox, oy), Offset(ex, ey), p);
        canvas.drawLine(Offset(ex, oy), Offset(ox, ey), p);
        break;
    }
  }

  @override
  bool shouldRepaint(_CaptionPainter old) =>
      old.glyph != glyph || old.color != color;
}

/// 右上角的最小化 / 最大化 / 关闭。
///
/// 尺寸按 Windows 自身的手感定：46 宽 × 满高，图形居中；关闭悬停时铺
/// 系统红 `#E81123`（这是 Windows 的固定值，不跟主题色走，用户对这个
/// 颜色的预期比「和品牌色一致」更强）。
class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    required this.glyph,
    required this.tooltip,
    required this.onTap,
    this.close = false,
  });

  final _CaptionGlyph glyph;
  final String tooltip;
  final VoidCallback onTap;
  final bool close;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color bg = _hover
        ? (widget.close
            ? const Color(0xFFE81123)
            : cs.onSurface.withValues(alpha: 0.08))
        : Colors.transparent;
    // 未悬停时用 onSurface 而不是 onSurfaceVariant：后者是 #45474C，
    // 在 1px 描边下抗锯齿会把它摊淡到接近 #B0B0B0，实测截图里几乎看不见。
    final Color fg = _hover && widget.close
        ? Colors.white
        : (_hover ? cs.onSurface : cs.onSurface.withValues(alpha: 0.78));

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 700),
      child: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: kFxCaptionButtonWidth,
            height: kFxTitleBarHeight,
            alignment: Alignment.center,
            color: bg,
            child: CustomPaint(
              size: const Size(_CaptionPainter._canvas, _CaptionPainter._canvas),
              painter: _CaptionPainter(glyph: widget.glyph, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

/// 品牌标记：主题色淡底 + 首字。
///
/// 和 `FxSideRail` 里那块保持同一个做法（那里也有一个 `_BrandMark`，
/// 因为是私有类不能跨文件复用；两处样式刻意一致）。
class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.dark, required this.size});

  final bool dark;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: dark ? 0.26 : 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Text(
        '复',
        style: TextStyle(
          fontSize: size * 0.54,
          height: 1.0,
          fontWeight: FontWeight.w700,
          color: cs.primary,
        ),
      ),
    );
  }
}

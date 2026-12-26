import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';
import 'package:zikzak_inappwebview/zikzak_inappwebview.dart';

import '../theme/fx_motion.dart';

/// 「站点使用须知」这类站内说明页的轻量 WebView 壳。
///
/// 为什么不复用主 WebView：主 WebView 承担着主题注入、分页、导航同步
/// 一整套职责，让它去加载一个性质完全不同的说明页，会把 `_path`、
/// 底部导航高亮、返回栈全部搅乱。所以单独开一个页面，只做三件事：
/// 加载、显示进度、能返回。
///
/// 只在移动端用。桌面端同样可用，但宽度收窄一档读起来更舒服。
class FxNoticePage extends StatefulWidget {
  const FxNoticePage({
    super.key,
    required this.url,
    required this.title,
    this.onClose,
    this.desktop = false,
  });

  final String url;
  final String title;
  final VoidCallback? onClose;
  final bool desktop;

  @override
  State<FxNoticePage> createState() => _FxNoticePageState();
}

class _FxNoticePageState extends State<FxNoticePage> {
  InAppWebViewController? _web;
  WebviewController? _winCtl;
  List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];
  double _progress = 0;
  bool _loading = true;
  bool _failed = false;
  bool _canBack = false;

  /// 「校园墙 MVP」那条站点顶栏（brand + 回到首页/登录/注册）在说明页里
  /// 没有意义 —— 用户已经在一个套了自绘标题栏的 WebView 壳里了，再显示
  /// 一条站点的导航只会让人以为能点出去。用 CSS 直接藏掉。
  ///
  /// 桌面端用 addScriptToExecuteOnDocumentCreated 在文档开始就注入，
  /// 整页刷新也会自动重来；移动端因为老插件不支持 document-start，
  /// 仍靠 load 回调 + 短轮询反复注入（幂等，style 节点用固定 id）。
  static const String _hideChromeCss = '''
(function(){
  try {
    if (!document.getElementById('__fx_hide_site_chrome')) {
      var s = document.createElement('style');
      s.id = '__fx_hide_site_chrome';
      s.textContent = 'header.topbar, .topbar { display:none !important; }';
      (document.head || document.documentElement).appendChild(s);
    }
  } catch (e) {}
  return '1';
})()
''';
  Timer? _chromeTimer;

  Future<void> _hideSiteChrome() async {
    try {
      if (_isDesktop) {
        final WebviewController? c = _winCtl;
        if (c == null) return;
        await c.executeScript(_hideChromeCss);
      } else {
        final InAppWebViewController? c = _web;
        if (c == null) return;
        await c.evaluateJavascript(source: _hideChromeCss);
      }
    } catch (_) {
      // 页面还没就绪时会抛，交给下一次重试。
    }
  }

  /// 移动端兜底：起一段短轮询反复注入（幂等），覆盖 load 回调不来 /
  /// 页面重新加载的情况。桌面端有 document-start 脚本，不需要轮询。
  void _armChromeHide() {
    if (_isDesktop) return;
    int ticks = 0;
    _chromeTimer?.cancel();
    _chromeTimer = Timer.periodic(const Duration(milliseconds: 250), (t) {
      ticks++;
      _hideSiteChrome();
      if (ticks >= 12) t.cancel();
    });
  }

  bool get _isDesktop => widget.desktop;

  @override
  void dispose() {
    _chromeTimer?.cancel();
    for (final StreamSubscription<dynamic> s in _subs) {
      s.cancel();
    }
    _subs = <StreamSubscription<dynamic>>[];
    // 控制器由本页创建，页面销毁时一并释放，避免 WebView2 环境引用泄漏。
    unawaited(_winCtl?.dispose());
    super.dispose();
  }

  void _setLoading(bool v, {bool resetFailed = false}) {
    if (!mounted) return;
    setState(() {
      _loading = v;
      if (resetFailed) _failed = false;
    });
  }

  /// 桌面端：用事件流代替轮询。loadingState 已经在 onWebViewCreated 之前
  /// 就接好，不会重演老插件「监听挂晚了、事件永远不来」的问题。
  void _listenDesktop(WebviewController c) {
    _subs.add(c.url.listen((String url) {
      _setLoading(true, resetFailed: true);
      _hideSiteChrome();
    }));
    _subs.add(c.loadingState.listen((LoadingState s) {
      switch (s) {
        case LoadingState.loading:
          _setLoading(true, resetFailed: true);
          _hideSiteChrome();
        case LoadingState.navigationCompleted:
          _setLoading(false);
          _hideSiteChrome();
        case LoadingState.none:
          break;
      }
    }));
    _subs.add(c.onLoadError.listen((_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }));
    _subs.add(c.historyChanged.listen((HistoryChanged h) {
      if (mounted) setState(() => _canBack = h.canGoBack);
    }));
  }

  Future<void> _goBack() async {
    if (_isDesktop) {
      final WebviewController? c = _winCtl;
      if (c != null) await c.goBack();
      return;
    }
    final InAppWebViewController? c = _web;
    if (c != null && await c.canGoBack()) {
      await c.goBack();
    }
  }

  Future<void> _reload() async {
    if (_isDesktop) {
      await _winCtl?.reload();
      return;
    }
    await _web?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool dark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      // 网页里还能后退时先退网页，退到头了才关壳。
      canPop: !_canBack,
      onPopInvokedWithResult: (bool didPop, Object? _) async {
        if (didPop) return;
        await _goBack();
        if (!_canBack) widget.onClose?.call();
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        body: SafeArea(
          child: Column(
            children: <Widget>[
              _buildBar(cs, dark),
              // 进度条只在加载时占位，加载完缩成 0 高度，避免页面跳动。
              AnimatedContainer(
                duration: FxMotion.fast,
                height: _loading ? 2 : 0,
                child: LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  minHeight: 2,
                  backgroundColor: Colors.transparent,
                ),
              ),
              Expanded(child: _buildBody(cs)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBar(ColorScheme cs, bool dark) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: '返回',
            icon: const Icon(Icons.arrow_back, size: 20),
            onPressed: () {
              if (_canBack) {
                unawaited(_goBack());
              } else {
                widget.onClose?.call();
              }
            },
          ),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
          ),
          // 重新加载：说明页是个长文档，万一断网了给一个重试的入口。
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh, size: 19),
            onPressed: () {
              _setLoading(true, resetFailed: true);
              _armChromeHide();
              unawaited(_reload());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ColorScheme cs) {
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.cloud_off_outlined, size: 34, color: cs.outline),
            const SizedBox(height: 10),
            Text('页面加载失败', style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 14),
            FilledButton.tonal(
              onPressed: () {
                _setLoading(true, resetFailed: true);
                _armChromeHide();
                unawaited(_reload());
              },
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_isDesktop) return _buildDesktopWebview();
    return _buildMobileWebview();
  }

  Widget _buildDesktopWebview() {
    final WebviewController? c = _winCtl;
    if (c == null) return const SizedBox.shrink();
    return Webview(c);
  }

  Widget _buildMobileWebview() {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(widget.url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        transparentBackground: false,
        supportZoom: false,
        // 说明页是纯文字长文档，用系统字体渲染比站点自带的字体更清晰。
        useHybridComposition: true,
      ),
      onWebViewCreated: (InAppWebViewController c) {
        _web = c;
        _armChromeHide();
      },
      onLoadStart: (InAppWebViewController c, WebUri? url) {
        _setLoading(true, resetFailed: true);
        _hideSiteChrome();
      },
      onLoadStop: (InAppWebViewController c, WebUri? url) async {
        final bool back = await c.canGoBack();
        _setLoading(false);
        if (mounted) setState(() => _canBack = back);
        _chromeTimer?.cancel();
        _hideSiteChrome();
      },
      onProgressChanged: (InAppWebViewController c, int p) {
        if (!mounted) return;
        setState(() => _progress = p / 100);
        if (p >= 90) _hideSiteChrome();
      },
      onReceivedError: (InAppWebViewController c, WebResourceRequest r,
          WebResourceError e) {
        // 只把「主文档」的失败当作整页失败，子资源失败不该挡住正文。
        if (r.isForMainFrame == true && mounted) {
          setState(() {
            _failed = true;
            _loading = false;
          });
        }
      },
    );
  }

  Future<void> _initDesktop(WebviewController c) async {
    try {
      await c.initialize();
      await c.addScriptToExecuteOnDocumentCreated(_hideChromeCss);
      _listenDesktop(c);
      await c.loadUrl(widget.url);
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  /// 桌面端控制器只建一次并常驻树上，避免每次 setState 都重建原生视图。
  WebviewController _ensureDesktopController() {
    final WebviewController? c = _winCtl;
    if (c != null) return c;
    final WebviewController ctl = WebviewController();
    _winCtl = ctl;
    unawaited(_initDesktop(ctl));
    return ctl;
  }

  @override
  void initState() {
    super.initState();
    if (_isDesktop) _ensureDesktopController();
  }
}

import 'dart:async';
import 'dart:collection';
import 'dart:convert' show jsonEncode, utf8;
import 'dart:io' show Directory, File, FileMode, HttpDate, Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';
import 'package:zikzak_inappwebview/zikzak_inappwebview.dart';

import '../ai/ai_hub_page.dart';
import '../state/fx_settings.dart';
import '../theme/fx_motion.dart';
import '../update/fx_update.dart';
import '../web/fx_auth.dart';
import '../web/fx_bridge.dart';
import '../web/fx_lucky.dart';
import 'auth_page.dart';
import 'fx_notice_page.dart';
import 'mine_page.dart';
import 'other_page.dart';
import 'settings_page.dart';
import 'widgets/fx_bottom_nav.dart';
import 'widgets/fx_floating_search.dart';
import 'widgets/fx_side_rail.dart';
import 'widgets/fx_title_bar.dart';
import 'widgets/fx_top_bar.dart';
import 'widgets/fx_update_dialog.dart';

/// 原生通道统一走 `kDeviceChannel`（定义在 update/fx_update.dart，名字是
/// `com.fxlovewall.app/device`，与 MainActivity.kt 里注册的一致）。
///
/// ⚠️ 这里曾经另外声明了一个 `com.fxlovewall.app/cache` 的通道 —— 通道名
/// 对不上，所有调用都抛 MissingPluginException 并被 catch 吞掉，
/// 「清除缓存」因此静默失效。不要在这里再声明第二个通道常量。

/// 卡片底色诊断开关�?
///
/// 排查「卡片主题色底不生效」时打开，把 WebView 里真正算出来�?
/// computedStyle / 像素结果打到 logcat（debugPrint �?logcat）�?
/// 该问题已定位并改�?layout_fix.js 内联上色（见 theme.css �?
/// layout_fix.js �?paintCards 的注释），所以这里保持关闭�?
/// 以后再遇到「注入的样式不生效」可以直接改�?true 复用它�?
const bool kDebugCardProbe = false;

/// 是否启用「原生坐标判定分享」这条兜底路径�?
///
/// 默认 **false**：网页里�?JS 拦截器（bindShareForms）在桥修好后能正常工作，
/// 再叠一层原生判定会让同一次点击触发两次（实测会把剪贴板写乱）�?
///
/// 留这个开关是为了将来某个平台�?JS 桥又失效时能立刻切回�?—�?
/// 实现�?`_maybeShareAt`（已实测可用，只是当前不需要）�?
const bool kUseNativeShareFallback = false;
/// 桌面端判定�?
///
/// �?`Platform.isWindows/isLinux/isMacOS` 而不是「屏幕宽�?> x」：
/// 安卓平板横屏虽然宽，但用户手里是触摸设备，底部导航更顺手�?
/// 桌面窗口就算被拖得很窄，鼠标点侧栏也比点底栏自然�?
/// 这是「按输入方式分流」而不是「按尺寸分流」�?
bool get _isDesktop {
  if (kIsWeb) return false;
  return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
}

/// 主壳：导�?+ 网页�?+ 三个原生页�?
///
/// 与旧 Kotlin 版的结构一一对应�?
///   · 网页层常驻在树上（绝不重建，否则 WebView 会丢状态、重新加载）
///   · 原生页以覆盖层的形式淡入到网页之�?
///   · 搜索栏与筛选胶囊只在首页信息流出现
///
/// 安卓端用底部导航；Windows / macOS / Linux 端把同一组导航项搬到
/// **可折叠侧边栏**�?00px 展开 / 64px 收起）。两种壳共用这一份状态与
/// 业务逻辑，只有「导航摆在哪」不�?—�?�?[_buildBottomNav] �?
/// [_buildSideRail] 的注释�?
///
/// ⚠️ v1.1.0 修的关键 bug（需�?13）：
///   旧实现用 `_isWebTab = _tab=='home' || _tab=='post'` 决定「原生覆盖层要不�?
///   让开」。于是从「我的」点「我的帖子」时，`_navigate('/my-posts')` 把网�?
///   加载出来了，�?`_tab` 仍然。'mine'，覆盖层继续压在 WebView 上面 —�?
///   页面**加载成功了，只是永远看不�?*，表现就是「点了没反应」�?
///   更糟的是 `_syncNav('/my-posts')` 又把 `_tab` 映射。'mine'，自己把自己按住�?
///
///   现在拆成两个独立的量�?
///     _tab       只管底部导航高亮（和网页路径解耦）
///     _webFront  只管「现在最上面是网页还是原生页�?
///   从原生页打开网页 = `_openWeb()`，它只翻 `_webFront`，不动高亮�?
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.settings,
    this.openAuthOnStart = false,
  });

  final FxSettings settings;

  /// 首次安装走完引导后为 true：主界面就位后自动弹出登录页。
  ///
  /// 做成「首帧之后再弹」而不是「直接显示登录页」，是因为登录页在
  /// [Scaffold] 内部（`_showAuth` 是它的一个状态），要先有一帧才能盖上去。
  /// 用 flag 而不是在 initState 里自己判断 `onboardSeen`，是因为这个时间点
  /// 只有 [main.dart] 的 _Bootstrap 知道 —— 老用户冷启动同样满足
  /// `onboardSeen == true`，自己判断会把所有人都弹一遍。
  final bool openAuthOnStart;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const String _host = 'www.fxlovewall.me';
  static const String _base = 'https://$_host';

  static const List<FxNavItem> _navItems = <FxNavItem>[
    FxNavItem(icon: Icons.home_outlined, label: '首页'),
    FxNavItem(icon: Icons.person_outline, label: '我的'),
    FxNavItem(icon: Icons.add, label: '发帖'),
    FxNavItem(icon: Icons.grid_view_outlined, label: '其他'),
    FxNavItem(icon: Icons.settings_outlined, label: '设置'),
  ];

  static const List<String> _tabs = <String>[
    'home', 'mine', 'post', 'other', 'settings'
  ];

  /// 侧边栏用的导航项（与 _navItems 同一组语义，只是布局不同）。
  ///
  /// 桌面端宽度够，给每项配一行小字说明 —— 手机上这一行会被挤掉，
  /// 所以只加在侧栏版本。它填的是「这项是干什么的」，不是内部路径
  /// （早期版本在这里显示 `/my-posts` 这种路由，对用户没有意义）。
  static const List<FxRailItem> _railItems = <FxRailItem>[
    FxRailItem(icon: Icons.home_outlined, label: '首页'),
    FxRailItem(icon: Icons.person_outline, label: '我的'),
    FxRailItem(icon: Icons.add, label: '发帖'),
    FxRailItem(icon: Icons.grid_view_outlined, label: '其他'),
    FxRailItem(icon: Icons.settings_outlined, label: '设置'),
  ];

  /// 这三个是原生页，其余走网页�?
  static const List<String> _nativeTabs = <String>['mine', 'other', 'settings'];

  late final FxBridge _bridge;
  InAppWebViewController? _web;
  WebviewController? _winCtl;

  /// 新插件的 WebviewValue 只有 isInitialized，没有 url 字段，
  /// 导航完成时想按地址收尾只能自己记住最近一次 url 事件。
  String _winUrl = '';
  bool _winCanBack = false;

  /// 桌面端事件订阅：webview_flutter_windows 用 stream 回报导航与消息，
  /// 不再依赖 400ms 轮询。控制器销毁时 stream 会 emit done，这里统一 cancel。
  final List<StreamSubscription<dynamic>> _winSubs =
      <StreamSubscription<dynamic>>[];

  String _tab = 'home';
  String _path = '/';
  String _query = '';
  bool _loggedIn = false;

  /// 当前登录的账号名。`null` = 未登录（或还没查出来）。
  ///
  /// 站点不提供 `/api/me`，账号名只能从页面的
  /// `<span class="muted">已登录：xxx</span>` 里抠；网页层更新它的时候顺手
  /// 把值带上来（见 [_refreshLogin]），「我的」页就不用再单独发一次请求。
  String? _username;

  /// 是否正显示原生登录 / 注册页。
  ///
  /// 它是**覆盖层**而不是一个 tab：登录页出现时底部导航不该在，返回也要
  /// 先退出登录页而不是回首页，所以用独立标记 + `PopScope` 处理，而不是
  /// 塞进 [_tabs]。
  bool _showAuth = false;

  /// 刚刚登录成功、但页面还没刷新完。
  ///
  /// 这段时间里 DOM 仍是未登录的旧页面，任何「查 logout 表单」的
  /// 判定都会返回 false。必须等新页面真的加载完才能重新判，否则
  /// 会把刚登上的状态当场冲掉（实测：登录框消失了，「我的」却还是
  /// 未登录）。
  bool _authPending = false;

  /// 打开登录页时是否直接落在注册表单。
  bool _authRegister = false;

  bool _loading = false;
  bool _failed = false;
  double _progress = 0;

  /// 网页层是否在最上面。false = 原生页覆盖着�?
  bool _webFront = true;

  /// 「站点使用须知」的轻量 WebView 壳是否打开。
  bool _showNotice = false;

  /// AI 工具箱是否作为覆盖层打开。
  ///
  /// 和登录页 / 使用须知同理：这是全屏任务，盖住网页和导航条，
  /// 返回键先退出工具箱而不是回首页，所以用独立标记。
  bool _showAi = false;

  /// AI「一键去发帖」待注入网页发帖框的文案。非 null 时，发帖页加载完成
  /// （两端分别是 onLoadStop / navigationCompleted）后会尝试填进输入框。
  String? _pendingPostText;

  // 上滑刷新（观察式：不改动 WebView 的手势处理）
  bool _atTop = true;

  /// 网页往下滚过一段距离后，把顶部浮动搜索胶囊收窄一点（iOS 的 collapsed
  /// search bar）。只做视觉收缩，不影响可用性。
  bool _searchCollapsed = false;
  double _pullStart = 0;
  double _pull = 0;

  /// 本次按下的起点与「是否移动过」，用于区分点击与滑动（分享判定用）�?
  Offset? _tapStart;
  bool _tapMoved = false;

  // 刷新过渡遮罩
  double _cover = 0;
  Duration _coverDur = FxMotion.fast;
  bool _coverOverlay = false;
  Timer? _coverSafety;

  // 滚动位置
  double _lastY = 0;
  String _lastUrlKey = '';
  double? _pendingRestoreY;
  bool _forceTopOnLoad = false;
  bool _userRefresh = false;

  /// 首页信息流的滚动位置。在「首�?�?帖子详情」时记下，供返回时还原�?
  /// �?-1 表示「没有待还原的位置」，�?null 写起来顺�?
  double _savedHomeY = -1;

  // 二次返回退�?
  DateTime? _lastBackAt;

  String? _pagerText;

  /// 今日幸运物品抽到的文字（需�?2）。null = 还没抽过，显示默认文案�?
  String? _luckyText;

  /// 正在抽取（防连点）�?
  bool _luckyBusy = false;

  /// 启动时的静默更新检查只跑一次�?
  bool _updateChecked = false;

  /// 桌面端侧边栏是否收起（只显示图标）。默认展开，让首次使用者看得到文字�?
  bool _railCollapsed = false;

  // 网页内容列（.container）在 WebView 视口里的几何比例。
  //
  // 为什么要用「比例」而不是直接沿用 CSS 里的 760/820/900：
  // WebView 的 CSS 视口宽度和 Flutter 的逻辑宽度不是同一个数（实测
  // 1600px 窗口下 CSS 视口 1208，Flutter 侧另有取值），两边各自拿自己的
  // 宽度套那三个断点，算出来的上限必然不同 —— 顶栏左缘就和卡片左缘错开
  // 十几像素，一眼看出上面原生、下面网页。
  //
  // 改成让网页自己量、把 left/width 相对视口的比例报上来，Flutter 再乘
  // 自己的可用宽度。比例与任何缩放系数都无关，所以两边必然对齐。
  double _webLeftRatio = -1;
  double _webWidthRatio = -1;

  /// 桌面端不再轮询页面状态，改由 WebView2 的 url / loadingState 流驱动注入。

  /// 上一次弹出「请先登录」的时间，用于防连点�?
  DateTime? _lastLoginPrompt;

  /// 当前版本号（原生读出，主要给设置页和更新检查用）�?
  FxAppVersion _version = FxAppVersion.unknown;

  FxSettings get _s => widget.settings;

  /// 顶部搜索栏只�?*软件主题**的首页信息流显示�?
  /// 网页主题下站点自带头部与搜索框，再叠一个就重复了�?
  bool get _showTopBar =>
      !_s.webTheme && _webFront && _tab == 'home' && _path == '/';

  @override
  void initState() {
    super.initState();
    _bridge = FxBridge(
      settings: _s,
      onEvent: _onWebEvent,
      desktop: _isDesktop,
    );
    _s.addListener(_onSettingsChanged);
    // 需�?7：启动时静默检查一次更新。延�?3 秒，别和首屏渲染抢时间；
    // 检查失败（没网 / 未配置仓库）完全不打扰用户�?
    unawaited(_loadVersion());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Timer(const Duration(seconds: 3), () => unawaited(_checkUpdate(silent: true)));
      // 首次安装走完引导 → 主界面就位后自动弹登录页。
      //
      // 延迟 520ms 再弹：主界面第一帧还在跑入场动画，立刻盖一层登录页会让
      // 「刚设置完主题色就进登录页」显得像是设置没生效。等动画落定再弹，
      // 用户能先看到自己刚选的主题色已经在首页生效了。
      if (widget.openAuthOnStart) {
        Timer(const Duration(milliseconds: 520), () {
          if (mounted && !_loggedIn) _openAuth();
        });
      }
    });
  }

  /// 读当前版本号（原�?packageManager）。失败保持「未知」，不影响其它功能�?
  Future<void> _loadVersion() async {
    final FxAppVersion v = await FxAppVersion.read();
    if (mounted) setState(() => _version = v);
  }

  /// 需�?7：查 GitHub 最�?release�?
  ///
  /// [silent] = true（启动时）：只有**确实有新版本**才弹层，其余情况静默�?
  /// [silent] = false（用户点「检查更新」）：无论结果都给他一个反馈�?
  Future<void> _checkUpdate({required bool silent}) async {
    if (_updateChecked && silent) return;
    _updateChecked = true;

    if (silent) {
      final FxUpdateResult r = await FxUpdate.check();
      if (!mounted) return;
      if (r.status == FxUpdateStatus.available && r.release != null) {
        await FxUpdateDialog.show(context, r.release!);
      }
      return;
    }

    // 手动检查：给个「正在检查」的即时反馈，避免用户以为没反应
    _toast('正在检查更新…');
    final FxUpdateResult r = await FxUpdate.check();
    if (!mounted) return;
    if (r.status == FxUpdateStatus.available && r.release != null) {
      await FxUpdateDialog.show(context, r.release!);
    } else {
      showUpdateToast(context, r);
    }
  }

  Future<void> _checkUpdateManual() => _checkUpdate(silent: false);

  @override
  void dispose() {
    _coverSafety?.cancel();
    for (final StreamSubscription<dynamic> s in _winSubs) {
      s.cancel();
    }
    _winSubs.clear();
    // WebviewController 持有原生 WebView2 实例；不释放的话进程退出前
    // 环境引用计数一直不为零，热重载后会留下多个内核实例。
    unawaited(_winCtl?.dispose());
    _s.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    // 主题�?/ 字号 / 背景 / 圆角 / 动画 / 每页条数 / 网页主题变了
    // �?重新注入并刷新原生界�?
    if (mounted) setState(() {});
    _inject();
  }

  // ---------------------------------------------------------------- 网页事件

  void _onWebEvent(FxWebEvent e) {
    switch (e.type) {
      case 'pager':
        if (!mounted) return;
        setState(() {
          _pagerText = (e.text ?? '').isEmpty ? null : e.text;
        });
      case 'nav':
        if (e.path != null) _syncNav(e.path!);
      case 'lucky':
        // 幸运物品已改�?Flutter 原生直连（见 _luckyItem），这条保留兼容旧注�?
        _applyLuckyCompat(e.ok ?? false, e.text ?? '');
      case 'busy':
        // 需�?4：网页自己在响应（表单提�?/ 站内链接 / 站点加载态）�?
        // 这类操作不换地址，onLoadStart 不会来，所以这里补一层薄膜过渡�?
        // 已经在整页遮罩里就不要再叠一层�?
        if (_cover != 1) {
          _beginCover(overlay: true);
        }
      case 'idle':
        // 站点请求收尾：让薄膜走完至少 1 秒再散（需求「同样做一�?1s 的过渡」）
        if (_coverOverlay) _endCoverWhenReady();
      case 'needLogin':
        // 需�?3：未登录点了点赞/收藏/评论/举报 �?引导登录
        _promptLogin();
      case 'share':
        // 需�?5：网页侧请求呼出系统分享面板
        unawaited(_shareText(e.text ?? '', e.subject ?? ''));
      case 'ready':
        break;
    }
  }

  /// 每次网页跳转都重算底部导航高亮（与旧�?tabForPath 同规则）�?
  void _syncNav(String path) {
    final String target = _tabForPath(path);
    if (!mounted) return;
    setState(() {
      _path = path;
      // ⚠️ 只在网页层在最上面时才改高亮。否则后台的网页导航会把用户
      // 正看着的设置页/我的页顶掉（需�?13 的另一半）�?
      if (_webFront && _tabs.contains(target) && target != _tab) {
        _tab = target;
      }
    });
  }

  /// 与旧 Kotlin �?tabForPath 同规则�?
  String _tabForPath(String path) {
    if (path.isEmpty || path == '/') return 'home';
    if (path.startsWith('/my-posts') || path.startsWith('/favorites')) {
      return 'mine';
    }
    if (path.startsWith('/post/new')) return 'post';
    if (path.startsWith('/daily') ||
        path.startsWith('/did-you-know') ||
        path.startsWith('/lucky-post')) {
      return 'other';
    }
    return _tab; // 帖子详情 / 登录页等：保持当前高�?
  }

  /// 把两端控制器统一收敛成「跑一段 JS、拿回结果」的回调。
  /// 两端返回值形态不同（老插件可能带引号，新插件已 jsonDecode），
  /// 所以统一封装一层，桥接层就不必到处写 `if (_isDesktop)`。
  Future<dynamic> _evalJs(String source) {
    if (_isDesktop) {
      final WebviewController? c = _winCtl;
      if (c == null) return Future<dynamic>.value(null);
      return c.executeScript(source);
    }
    final InAppWebViewController? c = _web;
    if (c == null) return Future<dynamic>.value(null);
    return c.evaluateJavascript(source: source);
  }

  /// 注入样式与脚本。两端各有一个控制器，统一走 [_evalJs] 适配。
  Future<bool> _inject() async {
    if (_isDesktop ? _winCtl == null : _web == null) {
      _fxlog('skip: no controller');
      return false;
    }
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    try {
      await _bridge.injectAll(_evalJs, dark: dark);
      _fxlog('ok dark=$dark webTheme=${_s.webTheme} pageSize=${_s.pageSize}');

      // 让网页把自己内容列的几何报上来（相对视口的比例），供顶栏对齐。
      try {
        // 量的是「内容区」而不是 .container 的边框盒：卡片的左缘在
        // container.left + container.padding-left 上，顶栏要贴的是卡片左缘。
        // 只报 container.left 会稳定偏出一个 padding-left（24px）。
        final Object? g = await _evalJs('(function(){try{'
            'var c=document.querySelector(".container");'
            'var vw=window.innerWidth||document.documentElement.clientWidth||1;'
            'if(!c||!vw)return "";'
            'var st=getComputedStyle(c);'
            'var pl=parseFloat(st.paddingLeft)||0;'
            'var pr=parseFloat(st.paddingRight)||0;'
            'var r=c.getBoundingClientRect();'
            'var innerLeft=r.left+pl;'
            'var innerW=r.width-pl-pr;'
            'if(!(innerW>0))return "";'
            'return (innerLeft/vw)+","+(innerW/vw);'
            '}catch(e){return "";}})()');
        final List<String> gp = (g?.toString() ?? '').split(',');
        if (gp.length == 2) {
          final double l = double.tryParse(gp[0]) ?? -1;
          final double wRatio = double.tryParse(gp[1]) ?? -1;
          if (l >= 0 && wRatio > 0 && mounted) {
            setState(() {
              _webLeftRatio = l;
              _webWidthRatio = wRatio;
            });
          }
        }
      } catch (_) {}
      return true;
    } catch (e, st) {
      // ⚠️ 以前这里没包 try：Windows 上如果 evaluateJavascript 抛错，
      // 异常会被 onLoadStop 的 async 边界吃掉，表现出来就是
      // 「注入完全没效果」但一行日志都没有（正是这次踩的坑）。
      _fxlog('FAILED: $e\n$st');
      return false;
    }
  }

  /// 把诊断写到文件�?
  ///
  /// 为什么不�?debugPrint：Windows 桌面上它走的是调试器输出通道�?
  /// 双击运行或重定向 stdout 都抓不到（实测日志文�?0 行）�?
  /// 写文件最可靠，也方便贴给排查者�?
  ///
  /// ⚠️ 必须显式指定 UTF-8：用默认编码写中文，在中�?Windows 上会变成
  /// 乱码（`来自表白墙` �?`鏉ヨ嚜琛ㄧ櫧澧欑殑`），排查时会被误导成
  /// 「数据本身坏了」�?
  void _fxlog(String msg) {
    try {
      final File f = File('${Directory.systemTemp.path}/fxlovewall-diag.log');
      f.writeAsStringSync('$msg\n',
          mode: FileMode.append, flush: true, encoding: utf8);
    } catch (_) {}
    debugPrint('[FX] $msg');
  }

  // ------------------------------------------------------- 桌面端 WebView2 事件

  /// 把 WebView2 的导航完成事件收敛成与手机端 onLoadStop 相同的收尾动作。
  /// 手机端靠 onLoadStop 注入样式、判登录、解除遮罩；新插件没有那两个回调，
  /// 这里用 loadingState 的 navigationCompleted 顶上。
  Future<void> _onWinLoaded(String url) async {
    final bool authPending = _authPending;
    await _inject();
    // 收遮罩紧跟注入：下面的滚动写入虽是异步，但不该让用户多等。
    _endCoverWhenReady();
    if (authPending) _authPending = false;
    await _refreshLogin();
    // AI「一键去发帖」：发帖页加载完后注入文案（找不到输入框会保留待办）。
    await _tryFillPost();

    // 新插件没有 onScrollChanged / scrollTo，滚动只能靠 executeScript。
    // 这里只写一次（导航刚完成时文档可能还没撑到最终高度），不轮询。
    final double? restore = _pendingRestoreY;
    _pendingRestoreY = null;
    final Uri u = Uri.tryParse(url) ?? Uri();
    if (restore != null && restore > 0) {
      try {
        await _evalJs('window.scrollTo(0,${restore.round()});1');
      } catch (_) {}
      if (u.path == '/') _savedHomeY = -1;
    } else if (_forceTopOnLoad || _userRefresh) {
      try {
        await _evalJs('window.scrollTo(0,0);1');
      } catch (_) {}
    }
    _forceTopOnLoad = false;
    _userRefresh = false;
    await _syncWinScroll();
  }

  /// 订阅桌面端控制器的事件流。新插件的事件全是 broadcast，
  /// 多个监听器互不干扰；dispose 时统一 cancel。
  void _listenDesktop(WebviewController c) {
    _winSubs.add(c.url.listen((String url) {
      final Uri u = Uri.tryParse(url) ?? Uri();
      // WebView2 没有 shouldOverrideUrlLoading，只能在 url 事件里判断站外地址：
      // 交给系统浏览器打开，同时把 WebView 拉回上一页。
      _winUrl = url;
      if (u.host.isNotEmpty && !_isOurHost(u.host)) {
        _fxlog('external url: $url');
        unawaited(_openExternal(url));
        unawaited(c.goBack());
        return;
      }
      _lastUrlKey = u.path;
      _syncNav(u.path);
    }));
    _winSubs.add(c.loadingState.listen((LoadingState s) {
      if (s != LoadingState.navigationCompleted) return;
      _fxlog('loaded: $_winUrl');
      unawaited(_onWinLoaded(_winUrl));
    }));
    _winSubs.add(c.historyChanged.listen((HistoryChanged h) {
      _winCanBack = h.canGoBack;
      if (mounted) setState(() {});
    }));
    _winSubs.add(c.onLoadError.listen((WebErrorStatus e) {
      // 新插件用 onLoadError 顶替手机端的 onReceivedError：加载失败也要收遮罩。
      _fxlog('load error: $e');
      if (mounted) setState(() => _failed = true);
      _releaseCover();
    }));
    _winSubs.add(c.webMessage.listen((dynamic msg) {
      // glue 的 Windows 分支直接用 chrome.webview.postMessage 发事件对象，
      // 消息已经过 jsonDecode，不再套 zikzak 的 _zikzakHandlerCall 协议层。
      final FxWebEvent? e = FxWebEvent.parse(msg);
      if (e != null) _onWebEvent(e);
    }));
  }

  /// 新插件没有 onScrollChanged。导航完成后读一次 window.scrollY，
  /// 只用来校正「回顶 / 顶部胶囊展开」这两个状态，不做轮询。
  Future<void> _syncWinScroll() async {
    try {
      final Object? v = await _evalJs('window.scrollY||0');
      final int y = (v is num) ? v.toInt() : int.tryParse('$v') ?? 0;
      if (!mounted) return;
      setState(() {
        _lastY = y.toDouble();
        _atTop = y <= 4;
        _searchCollapsed = y > 60;
      });
    } catch (_) {}
  }

  bool _isOurHost(String host) {
    final String baseHost = Uri.parse(_base).host;
    return host == baseHost ||
        host == 'www.$baseHost' ||
        baseHost == 'www.$host';
  }

  // ---------------------------------------------------------------- 导航

  String _homeUrl() =>
      '$_base/?q=${Uri.encodeComponent(_query)}&sort=${_s.sort}';

  /// 载入一个地址。默认拉一次过渡遮罩，免得刷新过程中闪出没注入样式的原始网页�?
  Future<void> _navigate(String url, {bool cover = true}) async {
    if (mounted) setState(() => _failed = false);
    _forceTopOnLoad = true;
    _pendingRestoreY = null;
    if (cover) _beginCover();
    if (_isDesktop) {
      await _winCtl?.loadUrl(url);
    } else {
      await _web?.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    }
  }

  /// 从原生页打开一个网页地址（需�?13 的正解）�?
  void _openWeb(String path) {
    if (mounted) {
      setState(() {
        _webFront = true;
        _failed = false;
      });
    }
    _navigate('$_base$path');
  }

  void _switchTab(String tab) {
    // 发帖页未登录时，站点会 302 到它自己的白底登录表单 ——
    // 那一屏和整个 App 的观感完全不一样。所以在这里先把用户
    // 引到原生登录页，登录成功后再回到发帖页。
    if (tab == 'post' && !_loggedIn) {
      if (_tab != 'post') setState(() => _tab = 'post');
      _openAuth();
      return;
    }

    final bool wantsWeb = !_nativeTabs.contains(tab);

    if (!wantsWeb) {
      // 原生页：只翻遮罩层，不碰网页
      setState(() {
        _tab = tab;
        _webFront = false;
      });
      if (tab == 'settings') _refreshLogin();
      return;
    }

    // 已经在同一个网页分区上：回到该分区的根（与旧版一致）
    if (tab == _tab && _webFront) {
      if (tab == 'home') {
        _refreshPage();
      } else {
        _navigate('$_base/post/new');
      }
      return;
    }

    setState(() {
      _tab = tab;
      _webFront = true;
    });
    if (tab == 'home') {
      // 需�?3：只有「从帖子详情点返回」才回到那条帖子在列表里的位置；
      // 其它任何入口（底部导航、详情里点别的链接）都回顶�?
      // 所以这里显式清掉待恢复的位置，只有 [_handleBack] 会把它放回去�?
      _pendingRestoreY = null;
      _forceTopOnLoad = true;
      _navigate(_homeUrl());
    } else {
      _navigate('$_base/post/new');
    }
  }

  /// 打开原生登录 / 注册页。
  void _openAuth({bool register = false}) {
    if (mounted) {
      setState(() {
        _showAuth = true;
        _authRegister = register;
      });
    }
  }

  void _closeAuth() {
    if (mounted) setState(() => _showAuth = false);
  }

  /// 打开原生 AI 工具箱覆盖层。
  void _openAi() {
    if (mounted) setState(() => _showAi = true);
  }

  void _closeAi() {
    if (mounted) setState(() => _showAi = false);
  }

  /// AI「一键去发帖」：关掉工具箱、跳发帖页，并在页面加载完成后把文案
  /// 注入发帖框。未登录时站点会把 /post/new 302 到登录表单，届时注入
  /// 会找不到输入框而静默跳过；登录成功回到发帖页后 [_pendingPostText]
  /// 仍在，下一轮加载就会补上。
  void _fillPostAndNavigate(String content) {
    _pendingPostText = content;
    if (mounted) setState(() => _showAi = false);
    _switchTab('post');
  }

  /// 把 [_pendingPostText] 注入当前页面的发帖输入框（若存在）。
  /// 站点是服务端整页渲染，输入框可能是 textarea 或 contenteditable；
  /// 两种都试，注入后派发 input 事件让站点的 JS 监听器同步状态。
  Future<void> _tryFillPost() async {
    final String? text = _pendingPostText;
    if (text == null || text.isEmpty) return;
    final String encoded = jsonEncode(text);
    final String js = '(function(){try{'
        'var t=$encoded;'
        'var el=document.querySelector("textarea[name=content],textarea#content,'
        'textarea.post-content,textarea[name=body],.post-editor textarea")'
        '||document.querySelector("[contenteditable=true]");'
        'if(!el)return 0;'
        'if(el.isContentEditable){el.textContent=t;}else{el.value=t;}'
        'el.dispatchEvent(new Event("input",{bubbles:true}));'
        'el.dispatchEvent(new Event("change",{bubbles:true}));'
        'el.focus();'
        'return 1;'
        '}catch(e){return 0;}})()';
    try {
      final Object? r = await _evalJs(js);
      if (r != null && r.toString() == '1') {
        _pendingPostText = null; // 注入成功，清掉待办
        _fxlog('AI post text injected');
      }
    } catch (_) {}
  }

  /// 登录成功后的收尾。
  ///
  /// 原生页只改了 cookie，网页 DOM 还是旧的 —— 必须 reload 一次，
  /// 否则用户回到首页会发现导航栏还是「登录 / 注册」。
  Future<void> _onAuthDone(String? username) async {
    if (mounted) {
      setState(() {
        _showAuth = false;
        _loggedIn = true;
        _username = username;
      });
    }
    _authPending = true;

    // reload 而不是 loadUrl：要保持用户当前所在的位置。
    // 手机端由 onLoadStop、桌面端由 navigationCompleted 解除 _authPending
    // 并重新判定登录态 —— 这里**不能**再调 _refreshLogin()，否则查的还是旧 DOM。
    if (_isDesktop) {
      await _winCtl?.reload();
    } else {
      await _web?.reload();
    }
    // 从「发帖」触发登录的，登录完就直接把人送到发帖页，
    // 不用让他再点一次。
    if (_tab == 'post') {
      await _navigate('$_base/post/new');
    }
    _toast('已登录${username == null || username.isEmpty ? '' : '：$username'}');
  }

  Future<void> _refreshLogin() async {
    // 登录刚成功、页面还在刷新的那段时间，DOM 是未登录的旧页面。
    // 这时候判定只会得到 false，把用户刚登上的状态冲掉。
    if (_authPending) return;
    // 判据是「DOM 里有没有 logout 表单」，不是「cookie 里有没有 session」—�?
    // 站点给每个匿名访客都会下发只�?csrf_token �?session cookie�?
    if (_isDesktop ? _winCtl == null : _web == null) return;
    final bool v = await _bridge.isLoggedIn(_evalJs);
    String? name;
    if (v) {
      try {
        final Object? r = await _evalJs(
            "(function(){var s=document.querySelector('.muted');"
            "var t=s?s.textContent:'';var m=t.match(/已登录[：:]\\s*([^\\s]+)/);"
            "return m?m[1]:'';})()");
        final String raw = r.toString().replaceAll('"', '').trim();
        if (raw.isNotEmpty && raw != 'null') name = raw;
      } catch (_) {}
    }
    if (mounted && (v != _loggedIn || name != _username)) {
      setState(() {
        _loggedIn = v;
        _username = v ? name : null;
      });
    }
  }

  /// 退出登录。
  ///
  /// 走原生 `POST /logout`，不再绕到 /my-posts 去找页面上的
  /// logout 表单——那条路要先加载一整页网页才能提交，
  /// 用户点一下「退出」看到的是网页先刷了一下。现在直接请求，
  /// 完事后再 reload 一次让页面同步状态。
  Future<void> _logout() async {
    final bool ok = await FxAuth.logout(
      cookiesProvider: _webCookies,
      onSetCookie: _writeWebCookie,
    );
    if (!ok) {
      // 退出失败不能装作没事：加载不到页面、没有 logout
      // 表单都会落到这里，此时退而求其次：把本站
      // cookie 全清掉（WebView 只服务本站，不会有副作用）。
      try {
        if (_isDesktop) {
          await _winCtl?.clearCookies();
        } else {
          await CookieManager.instance().deleteAllCookies();
        }
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _loggedIn = false;
        _username = null;
      });
    }
    await (_isDesktop ? _winCtl?.reload() : _web?.reload());
    if (_isDesktop) _authPending = false;
    await _refreshLogin();
    _toast(ok ? '已退出登录' : '已退出登录（本地会话已清除）');
  }

  /// 项目仓库地址（设置页「点个 Star 支持一下」用）。
  static const String _repoUrl =
      'https://github.com/ClearShadow-09/fxlovewall-app';

  /// 站点使用须知地址。
  static const String _noticeUrl = 'https://fxlovewall.me/compliance';

  void _openNotice() => setState(() => _showNotice = true);

  Future<void> _openExternal(String url) async {
    final Uri? u = Uri.tryParse(url);
    if (u == null) return;
    if (!await launchUrl(u, mode: LaunchMode.externalApplication)) {
      // 打不开就算�?
    }
  }

  // ------------------------------------------------------- 刷新过渡

  /// 刷新 / 跳转时的过渡遮罩。
  ///
  /// 遮罩由两层组成（见 [_buildCover]）：
  ///   1. 用户设的背景图（同透明度）—— 需求 15：过渡时保留背景
  ///   2. 主题底色 —— 它必须**不透明**，否则会露出底下未注入样式的原始网页
  /// 所以顺序是：底色在最下面保证「绝不露原页」，背景图叠在它上面做观感。
  ///
  /// ## 1.2.6：不再强制停留
  ///
  /// 旧实现给每次过渡都塞了一个「最短停留」（整页 1000ms、跳转 280ms），
  /// 于是**网速快的时候也被按住 1 秒**，用户感受就是「慢」。现在取消这个
  /// 下限：遮罩亮起 → 页面真的就绪（onLoadStop / 轮询检测到 ready）→
  /// 立刻收起；真实加载时间就是用户看到的时长。
  ///
  /// 兜底逻辑保留，但语义从「凑满最短时长」改成「别把用户永久关在遮罩里」：
  /// [_releaseSafety] 是纯超时熔断，不等任何东西。
  ///
  /// [overlay] 为 true 时**不**盖住旧页面，只在最上层做一层淡入淡出的薄膜
  /// （需求 14）：网页自己响应（点分页、提交表单等不换地址的操作）时用这个，
  /// 既有一致的过渡观感，又不会把页面擦掉。
  void _beginCover({bool overlay = false}) {
    _coverSafety?.cancel();
    if (!mounted) return;
    setState(() {
      _coverOverlay = overlay;
      _coverDur = FxMotion.fast;
      _cover = 1;
    });
    // 熔断：万一 onLoadStop / onReceivedError / 轮询都没来，遮罩也必须自己退。
    // 6 秒——慢网也够加载完一屏，同时把「真卡住」时的干等压到可忍范围。
    _coverSafety = Timer(const Duration(milliseconds: 6000), _releaseCover);
  }

  /// 页面已就绪：立刻收起遮罩（没有任何「最短时长」等待）。
  void _endCoverWhenReady() {
    if (_cover != 1) return;
    _releaseCover();
  }

  void _releaseCover() {
    _coverSafety?.cancel();
    if (!mounted) return;
    setState(() {
      _coverDur = FxMotion.slow;
      _cover = 0;
    });
  }

  /// 用户主动刷新：遮�?1 秒，且回到页面顶部（需�?10 + 11）�?
  Future<void> _refreshPage() async {
    _userRefresh = true;
    _pendingRestoreY = null;
    _forceTopOnLoad = true;
    _beginCover();
    if (_isDesktop) {
      // 新插件没有 scrollTo：刷新后由 navigationCompleted 的收尾回顶。
      await _winCtl?.reload();
      return;
    }
    final InAppWebViewController? c = _web;
    if (c == null) return;
    try {
      await c.scrollTo(x: 0, y: 0);
    } catch (_) {}
    await c.reload();
  }

  // ------------------------------------------------------- 上滑刷新

  void _onPointerDown(PointerDownEvent e) {
    _pullStart = e.position.dy;
    _pull = 0;
    // 这两个只有启用原生分享兜底时才需要，顺手记下开销可忽�?
    _tapStart = e.position;
    _tapMoved = false;
  }

  void _onPointerMove(PointerMoveEvent e) {
    // 记录是否发生过明显移动：只有「几乎没动」才算点击（分享判定要用），
    // 否则滑动浏览时会被误判成点到了分享按钮�?
    if (_tapStart != null &&
        (e.position - _tapStart!).distance > 12) {
      _tapMoved = true;
    }
    if (!_atTop) {
      if (_pull != 0) setState(() => _pull = 0);
      return;
    }
    final double dy = e.position.dy - _pullStart;
    // 只跟手向下拉；页面已在顶部时 WebView 本身不会滚动，所以不冲突
    if (dy > 0) {
      setState(() => _pull = dy.clamp(0, 160));
    } else if (_pull != 0) {
      setState(() => _pull = 0);
    }
  }

  void _onPointerUp(PointerEvent e) {
    final bool trigger = _pull > 90;
    final bool wasTap = !_tapMoved && _pull < 12;
    final Offset? start = _tapStart;
    setState(() => _pull = 0);
    _tapStart = null;
    _tapMoved = false;
    if (trigger) {
      _refreshPage();
      return;
    }
    // ⚠️ 分享原计划在这里做「原生坐标判定」，现已**停用**�?
    //
    // 原因：桥对象修好之后，网页里�?JS 拦截器（bindShareForms）已经能
    // 正常工作 —�?实测日志�?
    //     share req: text=[来自表白墙的最新分享：…]
    //     share result: true
    // 而这条原生兜底会**重复触发**同一次点击（两条路径都发请求），
    // 反而把剪贴板写乱。既�?JS 那条路已经通了，就不要再留第二条�?
    //
    // 保留 _maybeShareAt 的实现与开关，便于将来某个平台桥又坏掉时快速启用�?
    if (kUseNativeShareFallback && wasTap && start != null) {
      unawaited(_maybeShareAt(start));
    }
  }

  /// 反复把页面滚�?[y]，直到它稳住（需�?1 / 10）�?
  ///
  /// 为什么不能只滚一次：WebView �?`scrollTo` 会被**当时的文档高�?*夹住�?
  /// 站点是服务端整页渲染，`onLoadStop` 触发时图片往往还没解码、卡片还�?
  /// 撑开，文档只有最终高度的一�?—�?这时 `scrollTo(5000)` 实际只能�?2500�?
  /// 等布局长回来后用户就停在「网页正中间」，正是反馈里的现象�?
  ///
  /// 所以分四拍写回：立刻、下一帧�?00ms�?000ms。只要有一拍赶上布局完成
  /// 就会落到正确位置；后面的拍子写的是同一个值，不会抖�?
  Future<void> _restoreScroll(InAppWebViewController c, double y) async {
    final int target = y.round();
    for (final int delay in <int>[0, 16, 400, 1000]) {
      if (delay > 0) {
        await Future<void>.delayed(Duration(milliseconds: delay));
      }
      if (!mounted) return;
      try {
        await c.scrollTo(x: 0, y: target);
      } catch (_) {
        return;
      }
      // 到最后两拍时校准一下：如果实际位置已经接近目标就提前收工，
      // 免得在用户已经手动滑动之后又把他拽回去�?
      if (delay >= 400) {
        try {
          final int? cy = await c.getScrollY();
          if (cy == null) continue;
          final int cur = cy;
          if ((cur - target).abs() <= 8) {
            _lastY = cur.toDouble();
            return;
          }
          // 用户自己滑走了就别再纠正
          if ((cur - target).abs() > 120) {
            _lastY = cur.toDouble();
            return;
          }
        } catch (_) {}
      }
    }
    _lastY = target.toDouble();
  }

  /// 回顶同理（需�?10）：多写几拍，避免被矮文档夹住或又被内容顶下去�?
  ///
  /// �?[_restoreScroll] 的区别：这里目标恒为 0，所以要一直写到用�?
  /// 没有自己往下滑为止�?
  Future<void> _scrollTopAndKeep(InAppWebViewController c) async {
    for (final int delay in <int>[0, 16, 400, 1000]) {
      if (delay > 0) {
        await Future<void>.delayed(Duration(milliseconds: delay));
      }
      if (!mounted) return;
      try {
        final int? cy = await c.getScrollY();
        final int cur = cy ?? 0;
        // 用户已经自己滑动过了（下拉想看点别的），就不再强行拉回顶
        if (delay >= 400 && cur > 60) {
          _lastY = cur.toDouble();
          return;
        }
        await c.scrollTo(x: 0, y: 0);
      } catch (_) {
        return;
      }
    }
    _lastY = 0;
  }

  // ------------------------------------------------------- 返回键（需�?12�?

  /// 返回�?/ 边缘返回手势：先逐级往上，只有在首页根部连按两次才真正退出�?
  Future<void> _handleBack() async {
    // 0) 登录页盖在最上面 → 先关掉它。软性引导，退出登录页就是「先逛逛」。
    if (_showAuth) {
      _closeAuth();
      _resetExit();
      return;
    }

    // 0.5) AI 工具箱覆盖层 → 先退出工具箱（内部若处于配置子页，
    // AiHubPage 自己的 PopScope 会先处理，这里不会和它抢）。
    if (_showAi) {
      _closeAi();
      _resetExit();
      return;
    }

    // 1) 原生页压在网页上 �?退回首�?
    if (!_webFront) {
      _switchTab('home');
      _resetExit();
      return;
    }

    // 2) 网页自身还能后退 → 后退一页
    final bool canBack = _isDesktop
        ? (_winCtl != null && _winCanBack)
        : (_web != null && await _web!.canGoBack() == true);
    if (canBack) {
      // 需求 3：从帖子详情返回首页时，回到那条帖子原来的位置。
      // 判据是「当前在帖子详情 + 记过首页位置」两项同时成立；
      // 其它后退（登录页、分类页…）一律回顶。
      if (_path.startsWith('/post/') && _savedHomeY >= 0) {
        _pendingRestoreY = _savedHomeY;
        _forceTopOnLoad = false;
      }
      if (_isDesktop) {
        await _winCtl?.goBack();
      } else {
        await _web?.goBack();
      }
      _resetExit();
      return;
    }

    // 3) 不在首页根部 �?回首页（这种情况回顶，不还原位置�?
    if (_tab != 'home' || _path != '/') {
      _savedHomeY = -1;
      _switchTab('home');
      _resetExit();
      return;
    }

    // 4) 已经在首页根�?�?连按两次才退�?
    final DateTime now = DateTime.now();
    final DateTime? last = _lastBackAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      await SystemNavigator.pop();
      return;
    }
    _lastBackAt = now;
    _toast('再按一次返回键退出应用');
  }

  void _resetExit() => _lastBackAt = null;

  void _toast(String msg) {
    if (!mounted) return;
    final ScaffoldMessengerState m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(milliseconds: 1600),
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 22),
      ),
    );
  }

  // --------------------------------------------------- 今日幸运物品（需�?1�?

  /// 抽今日幸运物品，并把它显示在「今日幸运物品」那行文字上（需�?2）�?
  ///
  /// 改为 **Flutter 原生直连**（见 FxLucky 的注释）：原来在 WebView 里跑
  /// fetch 依赖 `window.FxWall` 注入成功 + 当前页面有那个被隐藏的表单，
  /// 实测点了没反应。原生直连不依赖任何注入，也不依赖当前在哪一页�?
  ///
  /// ⚠️ �?`dart:io` �?HttpClient 有自己独立的 cookie jar，和 WebView 不通�?
  /// 所以这里显式把 WebView �?cookie 读出来喂给它 —�?否则用户明明登录了，
  /// 接口也会当他没登录（未登录时服务端返�?400 + 一整页 HTML）�?
  Future<void> _luckyItem() async {
    if (_luckyBusy) return;
    setState(() => _luckyBusy = true);
    try {
      final FxLuckyResult r = await FxLucky.draw(
        cookiesProvider: _webCookies,
        onSetCookie: _writeWebCookie,
      );
      if (!mounted) return;
      if (r.ok && r.message.trim().isNotEmpty) {
        setState(() => _luckyText = r.message.trim());
      } else {
        setState(() => _luckyText = null);
        _toast(r.message.trim().isEmpty ? '抽取失败，请稍后再试' : r.message.trim());
      }
    } finally {
      if (mounted) setState(() => _luckyBusy = false);
    }
  }

  /// 读出 WebView 里本站的 cookie，拼成 `k=v; k=v` 形式。
  ///
  /// 桌面端走 WebviewController.getCookies：HttpOnly 的 session 用
  /// `document.cookie` 读不到，必须走原生 cookie 通道才能拿全。
  Future<String> _webCookies() async {
    if (_isDesktop) {
      final WebviewController? c = _winCtl;
      if (c == null) return '';
      try {
        final List<WebviewCookie> list = await c.getCookies(_base);
        return list.map((WebviewCookie k) => '${k.name}=${k.value}').join('; ');
      } catch (e) {
        debugPrint('读桌面 cookie 失败: $e');
        return '';
      }
    }
    try {
      final List<Cookie> list =
          await CookieManager.instance().getCookies(url: WebUri(_base));
      return list.map((Cookie c) => '${c.name}=${c.value}').join('; ');
    } catch (_) {
      return '';
    }
  }

  /// 把服务端新下发的 cookie 写回 WebView，保持两边会话一致。
  ///
  /// 桌面端必须把 HttpOnly / Secure 标志原样写回 WebView2 —— 站点的登录
  /// session 带这两个属性，用 `document.cookie` 写出来的同名 cookie 会被
  /// 浏览器当成另一份、请求时不带 HttpOnly 那份，表现就是登录一换页就掉线。
  Future<void> _writeWebCookie(Uri url, String setCookie) async {
    // Set-Cookie 形如 `name=value; Path=/; HttpOnly; Secure`
    final List<String> parts = setCookie.split(';');
    final int eq = parts.first.indexOf('=');
    if (eq <= 0) return;
    final String name = parts.first.substring(0, eq).trim();
    final String value = parts.first.substring(eq + 1).trim();
    if (name.isEmpty) return;

    if (_isDesktop) {
      final WebviewController? c = _winCtl;
      if (c == null) return;
      bool httpOnly = false;
      bool secure = false;
      String path = '/';
      String domain = '';
      WebviewCookieSameSite sameSite = WebviewCookieSameSite.lax;
      DateTime? expires;
      for (final String part in parts.skip(1)) {
        final int sep = part.indexOf('=');
        final String key = (sep < 0 ? part : part.substring(0, sep)).trim().toLowerCase();
        final String val = (sep < 0 ? '' : part.substring(sep + 1)).trim();
        switch (key) {
          case 'httponly':
            httpOnly = true;
            break;
          case 'secure':
            secure = true;
            break;
          case 'path':
            if (val.isNotEmpty) path = val;
            break;
          case 'domain':
            // WebView2 的 Domain 不接受开头的点。
            domain = val.replaceFirst(RegExp(r'^\.'), '');
            break;
          case 'samesite':
            switch (val.toLowerCase()) {
              case 'none':
                sameSite = WebviewCookieSameSite.none;
                break;
              case 'strict':
                sameSite = WebviewCookieSameSite.strict;
                break;
            }
            break;
          case 'expires':
            try {
              expires = HttpDate.parse(val);
            } catch (_) {}
            break;
        }
      }
      try {
        await c.setCookie(WebviewCookie(
          name: name,
          value: value,
          domain: domain.isEmpty ? url.host : domain,
          path: path,
          expires: expires,
          isSecure: secure,
          isHttpOnly: httpOnly,
          sameSite: sameSite,
        ));
      } catch (e) {
        debugPrint('写桌面 cookie 失败: $e');
      }
      return;
    }

    try {
      await CookieManager.instance().setCookie(
        url: WebUri('${url.scheme}://${url.host}'),
        name: name,
        value: value,
        path: '/',
      );
    } catch (_) {
      // 移动端理论上不会走到这里；真走到也兜一层 JS 写入。
      await _writeWebCookieByJs(name, value);
    }
  }

  /// 用 JS 写 cookie（仅手机端兜底路径）。
  Future<void> _writeWebCookieByJs(String name, String value) async {
    final InAppWebViewController? c = _web;
    if (c == null) return;
    // 值里可能带会破坏 JS 字面量的字符（session 目前是 base64 风格，但
    // 服务端换了签名方案就不能假设），统一做一次转义。
    String esc(String t) => t
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('\n', '')
        .replaceAll('\r', '');
    try {
      await c.evaluateJavascript(
        source: "document.cookie='${esc(name)}=${esc(value)}; "
            "path=/; secure; samesite=lax'; '1';",
      );
    } catch (_) {}
  }

  /// 兼容旧注入路径留下的 lucky 事件（网页那版已废弃，但胶水里还留着�?
  /// 万一别处触发也不该崩）�?
  void _applyLuckyCompat(bool ok, String text) {
    if (!mounted) return;
    if (ok && text.trim().isNotEmpty) {
      setState(() => _luckyText = text.trim());
    }
  }

  // ------------------------------------------------------- 未登录引导（需�?3�?

  /// 未登录时点了点赞/收藏/评论/举报 �?直接引导到登录页�?
  ///
  /// 刻意**�?*弹「请先登录」的确认框：那多一次点击，而用户点点赞的意�?
  /// 很明确。直接跳登录页，登录成功后站点自己会回到原页面�?
  void _promptLogin() {
    if (!mounted) return;
    // 防连点：同一个动作被快速点两次不该排两次跳�?
    final DateTime now = DateTime.now();
    if (_lastLoginPrompt != null &&
        now.difference(_lastLoginPrompt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastLoginPrompt = now;
    _toast('登录后才能点赞、收藏和评论');
    // 跳原生登录页而不是网页 /login：
    // 原生版能跟主题色 / 深色模式 / 字号设置走，网页版是一张
    // 白底的服务端渲染表单，深色模式下会闪出一整片白。
    _openAuth();
  }

  // ------------------------------------------------------- 分享（需�?5�?

  /// 呼出系统分享面板。文案由网页侧从站点�?data-share-text 取�?
  Future<void> _shareText(String text, String subject) async {
    _fxlog('share req: text=[$text]');
    if (text.trim().isEmpty) {
      _fxlog('share ABORT: text empty');
      return;
    }
    final bool ok = await FxUpdate.share(text.trim(), subject: subject);
    _fxlog('share result: $ok');
    if (!mounted) return;
    if (ok) {
      // 桌面端没有系统分享面板，实际行为是「复制到剪贴板」，所以要如实告诉用户
      if (_isDesktop) _toast('链接已复制到剪贴板');
    } else {
      _toast('没有找到可分享的应用');
    }
  }

  /// 手指抬起后，判断这次点击是否落在某个「分享」按钮上（需�?5）�?
  ///
  /// ## 为什么改成原生判�?
  ///
  /// 原方案是往页面注入 JS，拦�?.share-post-form �?submit/click，再通过
  /// `window.flutter_inappwebview.callHandler` 回传�?Dart�?
  ///
  /// 但实测（探针输出）：
  ///     fiw=undefined | FxWall=object | FxWall.send=function
  ///     call=THREW:Cannot read properties of undefined (reading 'callHandler')
  /// 也就�?*桥对�?`window.flutter_inappwebview` 压根没被注入**，`send()`
  /// 每次都抛异常，而它外面套着 `try/catch {}` —�?异常被静默吞掉，
  /// 表现为「点了完全没反应，且一行日志都没有」。两端都中招�?
  ///
  /// 与其去赌各平台的注入时序，不如彻底不依赖它：�?Flutter 在拿到点�?
  /// 坐标后，�?`document.elementFromPoint` 问页面「这个点上是什么元素」，
  /// 如果落在分享按钮里就�?`data-share-text` 取回来�?
  /// 这条路径只用�?evaluateJavascript（两端都稳定可用），不碰任何桥对象�?
  ///
  /// 代价：站点的分享计数（POST /post/N/share）不再发生。这是既有的�?
  /// 用户已确认的取舍（需�?5 明确选了「原生分享面板」）�?
  Future<void> _maybeShareAt(Offset globalPos) async {
    _fxlog('maybeShareAt: $globalPos');
    final InAppWebViewController? c = _web;
    if (c == null || !mounted) {
      _fxlog('maybeShareAt: no controller/mounted');
      return;
    }
    // 页面坐标系：Listener 给的是全局坐标，先换算�?WebView 内部坐标
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final Offset local = box.globalToLocal(globalPos);
    // ⚠️ 不要手工扣顶栏高度猜坐标 —�?猜错就整个失效（踩过�?
    // 扣了 104px，实际该�?104，导�?y 偏上 104 而永远找不到按钮）�?
    // 改为让页面自己换算：�?Flutter 的局部坐标交�?JS�?
    // 由它�?document.elementFromPoint 判断，并�?getBoundingClientRect
    // 交叉验证到底是哪个元素�?
    final double px = local.dx;
    final double py = local.dy;

    try {
      final Object? r = await c.evaluateJavascript(source: '''
(function(){
  try{
    var el = document.elementFromPoint($px, $py);
    if (!el) { return 'NONE'; }
    var f = el.closest ? el.closest('.share-post-form') : null;
    if (!f) {
      return 'MISS:' + el.tagName + '.' + (el.className || '');
    }
    return 'HIT:' + (f.getAttribute('data-share-text') || 'FALLBACK');
  }catch(e){ return 'ERR ' + e; }
})()''');
      final String s = r?.toString() ?? '';
      _fxlog('maybeShareAt: ($px,$py) -> $s');
      if (s.startsWith('HIT:')) {
        final String payload = s.substring(4);
        if (payload == 'FALLBACK' || payload.isEmpty) {
          await _shareText('来自表白墙的分享：\$_base', '复兴表白墙');
        } else {
          await _shareText(payload, '复兴表白墙');
        }
      }
    } catch (e) {
      _fxlog('maybeShareAt err: $e');
    }
  }

  // ------------------------------------------------- 清除缓存（需求 16）

  /// 清缓存并报告清掉了多少 —— 但**绝不动 Cookie**，所以不会把用户踢下线。
  ///
  /// ⚠️ 这里曾经用错通道名（`com.fxlovewall.app/cache`），而 Kotlin 侧注册的是
  /// `com.fxlovewall.app/device` —— 调用直接抛 MissingPluginException，
  /// 被 catch 吞掉后表现为「清除缓存按钮点了没反应」。
  /// 方法名同样要对齐：量大小是 `cacheSize`（不是 `size`）。
  Future<void> _clearCache() async {
    int before = 0;
    try {
      before = (await kDeviceChannel.invokeMethod<int>('cacheSize')) ?? 0;
    } catch (e) {
      // 通道不可用（例如非 Android）就退化成只报「已清除」
      _fxlog('cacheSize failed: $e');
    }

    if (_isDesktop) {
      // 新插件用 controller 实例清 WebView2 的缓存；老插件是静态方法。
      try {
        await _winCtl?.clearCache();
      } catch (e) {
        debugPrint('清桌面缓存失败: $e');
      }
    } else {
      await InAppWebViewController.clearAllCache();
    }
    try {
      await kDeviceChannel.invokeMethod<void>('clearWebStorage');
    } catch (_) {}

    int after = before;
    if (before > 0) {
      // clearAllCache 是异步落盘的，稍微等一下再量，否则差值是 0
      await Future<void>.delayed(const Duration(milliseconds: 700));
      try {
        after = (await kDeviceChannel.invokeMethod<int>('cacheSize')) ?? before;
      } catch (_) {}
    }

    final int freed = (before - after).clamp(0, before);
    _toast(freed > 0
        ? '已清除缓存 ${_fmtSize(freed)}'
        : '缓存已清除');
    await _refreshLogin();
  }

  static String _fmtSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  // ---------------------------------------------------------------- 构建

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;

    return PopScope(
      // 需�?12：返回键永远不直接退出，先交�?_handleBack 逐级往上�?
      // canPop:false 之后，系统的边缘返回手势也会走同一条路�?
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        unawaited(_handleBack());
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        // 玻璃导航栏要能透出下面的内容，所以 body 必须延伸到导航栏后面；
        // 否则 BackdropFilter 采样到的只是 Scaffold 的纯色背景，
        // 看起来就和不透明没区别（踩过这个坑）。
        // 非玻璃模式下保持 false，避免内容被导航条挡住。
        extendBody: !_isDesktop && _s.glassNav && !_showAuth,
        body: _showAuth
            ? _buildAuthPage()
            : _showAi
                // AI 工具箱：全屏任务，盖住网页和导航条。
                ? AiHubPage(
                    key: const ValueKey<String>('ai-hub'),
                    settings: _s,
                    cookiesProvider: _webCookies,
                    desktop: _isDesktop,
                    onFillPost: _fillPostAndNavigate,
                  )
                : _showNotice
                // 使用须知是全屏任务：盖住网页和导航条，读完返回原处。
                ? FxNoticePage(
                    url: _noticeUrl,
                    title: '站点使用须知',
                    desktop: _isDesktop,
                    onClose: () => setState(() => _showNotice = false),
                  )
                : (_isDesktop
                    ? _buildDesktopChrome(cs)
                    : _buildMobileBody(cs)),
        // 安卓端保留底部导航；桌面端导航已搬到左侧，这里不再显示。
        //
        // 手机端用 liquid_glass_renderer 的 GPU 折射玻璃，桌面端用自写的
        // BackdropFilter 版 —— 原因见 FxNavStyle 的注释（Windows 上
        // Flutter GPU 不可用）。设置里关掉玻璃效果时两者都退回纯色条。
        // 登录页盖在最上面时导航条也要让开：那是全屏任务，不是浏览。
        bottomNavigationBar: (_isDesktop || _showAuth || _showAi || _showNotice)
            ? null
            : FxBottomNav(
                items: _navItems,
                index: _tabs.indexOf(_tab),
                style: !_s.glassNav
                    ? FxNavStyle.flat
                    : FxNavStyle.liquid,
                onChanged: (int i) => _switchTab(_tabs[i]),
              ),
      ),
    );
  }

  /// 顶部搜索区。手机端在正文流上方，桌面端嵌进右侧卡片顶部。
  ///
  /// 抽成一个方法是因为两个外壳都要它，而且切换动画的 key 必须稳定
  /// （用同一个 ValueKey，AnimatedSwitcher 才不会每次都当成新子树重建）。
  Widget _buildTopBar({required bool embedded}) {
    return AnimatedSize(
      duration: FxMotion.fast,
      curve: FxMotion.enter,
      child: AnimatedSwitcher(
        duration: FxMotion.fast,
        switchInCurve: FxMotion.enter,
        switchOutCurve: FxMotion.exit,
        transitionBuilder: (Widget child, Animation<double> a) => FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, -0.06),
              end: Offset.zero,
            ).animate(a),
            child: child,
          ),
        ),
        child: _showTopBar
            ? FxTopBar(
                key: const ValueKey<String>('topbar'),
                contentLeftRatio: _webLeftRatio,
                contentWidthRatio: _webWidthRatio,
                query: _query,
                sort: _s.sort,
                onSearch: (String q) {
                  _query = q;
                  _navigate(_homeUrl());
                },
                onSort: (String v) {
                  _s.sort = v;
                  _navigate(_homeUrl());
                },
                onLuckyPost: () => _openWeb('/lucky-post'),
                onLuckyItem: () => unawaited(_luckyItem()),
                luckyText: _luckyText,
                desktop: _isDesktop,
                embedded: embedded,
                // 手机端搜索交给常驻的浮动胶囊，顶栏只留排序与幸运物品。
                showSearch: _isDesktop,
              )
            : const SizedBox.shrink(key: ValueKey<String>('notopbar')),
      ),
    );
  }

  /// 手机端外壳：SafeArea + 竖向「顶栏 / 内容」。
  Widget _buildMobileBody(ColorScheme cs) {
    return SafeArea(
      bottom: false,
      child: Column(
        children: <Widget>[
          _buildTopBar(embedded: false),
          Expanded(child: _buildContent()),
        ],
      ),
    );
  }

  /// 桌面端外壳：微信电脑版式。
  ///
  /// 结构自下而上三层：
  ///   1. 窗口最外一层是 `Scaffold.backgroundColor`（白 / 深灰），
  ///      标题栏与左侧导航都**透明地坐在这层上** —— 这就是「融合」的全部
  ///      秘密：不是两块颜色调成一样，而是根本没有第二块颜色。
  ///   2. 自绘标题栏（44 高），左段宽度与侧栏同步收放。
  ///   3. 右侧内容区包进一张圆角卡片：白底 + 1px 发丝描边 + 极淡投影。
  ///      描边负责在「白底叠白底」时画出边界，投影负责让卡片浮起来；
  ///      只有阴影没有描边的话，浅色下几乎看不见。
  ///
  /// 为什么不在这一层画 `SafeArea`：Windows 没有刘海也没有手势条，
  /// 加了只会在最大化时白白让出四边。
  Widget _buildDesktopChrome(ColorScheme cs) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final double railWidth = _railCollapsed
        ? FxSideRail.collapsedWidth
        : FxSideRail.expandedWidth;

    // 整个桌面外壳铺一层 surfaceContainer（浅灰 / 深灰），
    // 标题栏与左侧导航**都不画自己的底色**，于是它们天然同色 ——
    // 这是「融合」最省事也最不容易出错的做法：没有第二块颜色就不存在
    // 两块颜色对不上的问题。右侧内容卡片再铺 cs.surface（白），
    // 灰底衬白卡，层次一眼分得开。
    //
    // 外面再套一层 [FxWindowResizeBorder]：窗口是无边框的（原生边框被
    // `WM_NCCALCSIZE` 裁掉了），Flutter 视图又铺满整个客户区，系统的
    // `WM_NCHITTEST` 收不到边缘命中，窗口四边就完全拖不动。这一圈隐形
    // 触条负责把「用户想缩放」翻译成给原生侧的 `startResize` 调用。
    return FxWindowResizeBorder(
      child: ColoredBox(
        color: cs.surfaceContainer,
        child: Column(
          children: <Widget>[
            FxTitleBar(
              railWidth: railWidth,
              title: '复兴表白墙',
              railCollapsed: _railCollapsed,
              onToggleRail: () =>
                  setState(() => _railCollapsed = !_railCollapsed),
            ),
            Expanded(
              child: Row(
                children: <Widget>[
                  FxSideRail(
                    items: _railItems,
                    index: _tabs.indexOf(_tab),
                    onChanged: (int i) => _switchTab(_tabs[i]),
                    collapsed: _railCollapsed,
                    // 桌面端不用玻璃：侧栏底下就是一层纯色，模糊一个纯色
                    // 出来还是同一个颜色，白白多一层 BackdropFilter 的开销。
                    glass: false,
                    borderless: true,
                    showHeader: false,
                    versionName: 'v${_version.versionName}',
                    // 「设置」固定到底部功能区，不跟着主功能一起漂。
                    settingsIndex: _tabs.indexOf('settings'),
                    onToggle: () =>
                        setState(() => _railCollapsed = !_railCollapsed),
                  ),
                  Expanded(
                    child: Padding(
                      // 左侧 4px 让卡片与侧栏之间留一道极窄的缝（贴死会显得
                      // 卡片「长」在侧栏上）；右侧与底部 8px 让卡片四周的
                      // 圆角与投影有落地空间。
                      padding: const EdgeInsets.fromLTRB(4, 0, 8, 8),
                      child: Container(
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: cs.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.55),
                          ),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: dark ? 0.26 : 0.05),
                              blurRadius: 18,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Column(
                          children: <Widget>[
                            _buildTopBar(embedded: true),
                            Expanded(child: _buildContent()),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    return Stack(
      children: <Widget>[
        // ---- 网页层：常驻，绝不从树上移除 ----
        Positioned.fill(
          child: Listener(
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerUp,
            child: Stack(
              children: <Widget>[
                Positioned.fill(child: _buildWebView()),
                // 下拉刷新指示�?
                _buildPullIndicator(),
                // 顶部加载进度
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedOpacity(
                    opacity: _loading ? 1 : 0,
                    duration: FxMotion.fast,
                    child: LinearProgressIndicator(
                      value: _progress == 0 ? null : _progress,
                      minHeight: 3,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                ),
                if (_failed) _buildError(),
                // ---- 刷新过渡遮罩：盖住旧页面 / 盖住未注入样式的原始网页 ----
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: _cover < 0.02,
                    child: AnimatedOpacity(
                      opacity: _cover,
                      duration: _coverDur,
                      curve: FxMotion.enter,
                      child: _buildCover(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // ---- 原生页覆盖层：淡�?+ 轻微上移 ----
        // ---- 浮动搜索胶囊：常驻在网页之上，原生页不显示 ----
        //
        // 放在原生页覆盖层**之前**，这样切到「我的 / 设置」时它自然被盖住，
        // 不用再写一套显隐判断。只做移动端：桌面端工具栏那张卡片顶部的搜索
        // 框本来就是常驻的，再浮一个就是两个搜索框。
        // 只在首页信息流出现：发帖页、帖子详情、搜索页都有自己的
        // 输入位置，再浮一个搜索胶囊就重复了。
        if (!_isDesktop && _webFront && !_showAuth && _path == '/')
          Positioned(
            // 不用再减状态栏高度：手机外壳的 SafeArea 已经把顶部安全区吃掉，
            // 这里的 0 就是「安全区下缘」。多加一次会空出一条状态栏那么高的缝。
            top: 0,
            left: 0,
            right: 0,
            child: FxFloatingSearch(
              query: _query,
              collapsed: _searchCollapsed,
              // 设置里关掉液态玻璃时，搜索框也退回实色输入框，
              // 不然「全站都关玻璃了，就这个还半透明」很奇怪。
              glass: _s.glassNav,
              onSearch: (String q) {
                _query = q;
                _navigate(_homeUrl());
              },
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: _webFront,
            child: AnimatedSwitcher(
              duration: FxMotion.medium,
              switchInCurve: FxMotion.enter,
              switchOutCurve: FxMotion.exit,
              transitionBuilder: (Widget child, Animation<double> a) =>
                  FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(0, FxMotion.decorative ? 0.02 : 0),
                    end: Offset.zero,
                  ).animate(a),
                  child: child,
                ),
              ),
              // 网页在前面时，原生层整个不建 —�?少一层被误压在上面的风险
              child: _webFront
                  ? const SizedBox.shrink(key: ValueKey<String>('noweb'))
                  : _buildNativePage(),
            ),
          ),
        ),
      ],
    );
  }

  /// 原生登录 / 注册页。
  ///
  /// 这是个全屏覆盖层：盖住网页也盖住原生页，底部导航同时让开（见 build 里
  /// 的 `_showAuth` 判断）。用覆盖层而不是新路由，是因为它必须能和
  /// [_handleBack]、[_switchTab] 这套既有导航共存，而不引入 Navigator 栈。
  Widget _buildAuthPage() {
    return AuthPage(
      key: ValueKey<String>('auth:${_authRegister ? 'r' : 'l'}'),
      settings: _s,
      cookiesProvider: _webCookies,
      onSetCookie: _writeWebCookie,
      startInRegister: _authRegister,
      desktop: _isDesktop,
      onDone: (String? name) => unawaited(_onAuthDone(name)),
      // 软性引导：不登录也能逛。用户明确要的是「跳过去但可跳过」。
      onSkip: _closeAuth,
    );
  }

  Widget _buildNativePage() {
    switch (_tab) {
      case 'settings':
        return SettingsPage(
          key: const ValueKey<String>('settings'),
          settings: _s,
          loggedIn: _loggedIn,
          onLogin: () => _openAuth(),
          onRegister: () => _openAuth(register: true),
          onLogout: _logout,
          onOpenSite: () => _openExternal(_base),
          onOpenRepo: () => _openExternal(_repoUrl),
          onOpenNotice: _openNotice,
          onClearCache: _clearCache,
          onCheckUpdate: _checkUpdateManual,
          versionName: _version.versionName,
          desktop: _isDesktop,
        );
      case 'mine':
        return MinePage(
          key: const ValueKey<String>('mine'),
          settings: _s,
          loggedIn: _loggedIn,
          username: _username,
          onOpen: _openWeb,
          onLogin: () => _openAuth(),
          onRegister: () => _openAuth(register: true),
          onLogout: _logout,
          desktop: _isDesktop,
        );
      case 'other':
        return OtherPage(
          key: const ValueKey<String>('other'),
          onOpen: _openWeb,
          desktop: _isDesktop,
          onOpenAi: _openAi,
        );
      default:
        return const SizedBox.shrink(key: ValueKey<String>('noweb'));
    }
  }

  /// 桌面端控制器只建一次并常驻，避免每次 setState 都重建原生 WebView2。
  /// initialize() 是有引用计数的，重复初始化抛异常，所以必须幂等。
  WebviewController _ensureDesktopController() {
    final WebviewController? c = _winCtl;
    if (c != null) return c;
    final WebviewController ctl = WebviewController();
    _winCtl = ctl;
    unawaited(_initDesktopWeb(ctl));
    return ctl;
  }

  Future<void> _initDesktopWeb(WebviewController c) async {
    try {
      await c.initialize();
      // glue 必须在文档开始就跑：它要给 window.chrome.webview.postMessage
      // 建立桥、并 patch history，晚注入会漏掉首屏的 ready/nav 事件。
      await c.addScriptToExecuteOnDocumentCreated(FxBridge.glue);
      _listenDesktop(c);
      _winUrl = _homeUrl();
      await c.loadUrl(_winUrl);
    } catch (e, st) {
      _fxlog('desktop init FAILED: $e\n$st');
      if (mounted) setState(() => _failed = true);
    }
  }

  Widget _buildWebView() {
    if (_isDesktop) {
      final WebviewController c = _ensureDesktopController();
      return Webview(c);
    }
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(_homeUrl())),
      // ⚠️ initialUserScripts **只有移动端能�?*�?
      //
      // Windows �?zikzak_inappwebview_windows 没有实现它（该平台源码里
      // UserScript 出现 0 次）。传进去会让平台层初始化整体抛异常，而那�?
      // 异常�?platform 文件里的 `catch (e) { print(...) }` 吞掉 —�?
      // 表现出来就是「网页能显示，但 onLoadStart/onLoadStop 永远不触发�?
      // 注入完全没效果」，且一行日志都没有（这次踩的坑）�?
      //
      // 桌面端改�?injectAll �?evaluateJavascript 自行注入胶水
      // （见 FxBridge.injectAll 顶部�?$glue 的说明）�?
      initialUserScripts: _isDesktop
          ? null
          : UnmodifiableListView<UserScript>(<UserScript>[
              UserScript(
                source: FxBridge.glue,
                injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
              ),
            ]),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        // 下面这几个是 Android 专属开关。桌面端传了没意义，而且
        // useShouldOverrideUrlLoading 会要求平台实�?
        // shouldOverrideUrlLoading —�?Windows 实现里根本没有这个方法，
        // 很可能就是它让平台层初始化抛异常的。所以只在移动端设置�?
        databaseEnabled: !_isDesktop,
        useShouldOverrideUrlLoading: !_isDesktop,
        mediaPlaybackRequiresUserGesture: !_isDesktop,
        supportZoom: false,
        builtInZoomControls: false,
        displayZoomControls: false,
        verticalScrollBarEnabled: false,
        horizontalScrollBarEnabled: false,
        transparentBackground: false,
        overScrollMode: _isDesktop ? null : OverScrollMode.NEVER,
        // Android 的 WebView 默认走 Hybrid Composition（HC）：平台视图由
        // Android 在 view 层级合成，根本不在 Flutter 的 layer tree 里。
        // 后果是任何玻璃效果（BackdropFilter / Flutter GPU 采样）都取不到
        // 网页像素，导航栏只会剩自己的色调 —— 实测就是一整块不透明灰。
        //
        // 改成 false 后走 TLHC（Texture Layer Hybrid Composition）：平台视图
        // 先渲进纹理、再参与 Flutter 合成，玻璃才折射得到下面的网页。
        // 官方文档也写明了「不支持 TLHC 时自动回落 HC」，所以是安全的降级；
        // 唯一代价是 pull-to-refresh 需要 HC —— 本项目没用它（自带下拉刷新）。
        // 其它平台没有这个开关，传 null 保持默认。
        useHybridComposition: Platform.isAndroid ? false : null,
      ),
      onWebViewCreated: (InAppWebViewController c) {
        _web = c;
        _fxlog('onWebViewCreated');
        c.addJavaScriptHandler(
          handlerName: FxBridge.handlerName,
          callback: (List<Object?> args) => _bridge.handleCall(args),
        );
      },
      onLoadStart: (InAppWebViewController c, WebUri? url) {
        _fxlog('onLoadStart url=$url');
        if (!mounted) return;
        // 需�?19：同页刷新（例如提交评论�?POST 回同一地址）要保留滚动位置�?
        // 判据是「新地址与当前地址完全一致」，且这次不是用户主动刷新�?
        // 也不是我们主动导�?—�?后两种情况按需�?10 必须回到顶部�?
        //
        // ⚠️ 需�?3 的「从详情返回首页」也会走到这里，那条路径的目标地址
        // （`/?q=&sort=latest`）和 _lastUrlKey（`/post/282`）不同，所以不会被
        // 覆盖；但为稳妥起见仍然显式让开：_pendingRestoreY 已经�?_handleBack
        // 设好时才不插手�?
        if (url != null && !_userRefresh && !_forceTopOnLoad
            && _pendingRestoreY == null) {
          final String key = '${url.path}${url.query}';
          if (key == _lastUrlKey && _lastY > 40) {
            _pendingRestoreY = _lastY;
          }
        }
        setState(() {
          _loading = true;
          _progress = 0;
          _failed = false;
        });
      },
      onLoadStop: (InAppWebViewController c, WebUri? url) async {
        _fxlog('onLoadStop url=$url mounted=$mounted');
        if (!mounted) return;
        setState(() => _loading = false);
        await _inject();
        // ⚠️ 收遮罩必须**紧跟注入**，不能挪到函数末尾：下面「回顶 / 还原位置」
        // 是多次延时重试（0 + 16 + 400 + 1000ms，还要来回 evaluate），
        // 排在它后面等于让用户对着遮罩多等 1.4 秒（踩过）。
        _endCoverWhenReady();
        // 新页面已经就位：登录态可以重新判了。
        _authPending = false;
        await _refreshLogin();
        // AI「一键去发帖」：发帖页加载完后注入文案。
        await _tryFillPost();

        if (url != null) {
          _syncNav(url.path);
          _lastUrlKey = '${url.path}${url.query}';
        }

        // 需�?10：用户主动导�?/ 刷新 �?回到最顶部
        // 需�?19：同页刷�?�?回到原来的位�?
        // 需�?3 ：从帖子详情返回 �?回到那条帖子的位置（�?_handleBack 设置�?
        final double? restore = _pendingRestoreY;
        _pendingRestoreY = null;
        if (restore != null && restore > 0) {
          // ⚠️ 还原必须**重试**，一次是还原不准的�?
          // 原因：onLoadStop 触发时，站点的卡�?图片往往还没完成布局�?
          // 此刻文档高度可能只有最终的一半，scrollTo(y) 会被夹到那个矮高度上�?
          // 等布局长回来后位置就“卡在中间”了 —�?用户反馈�?
          // 「从详情返回时停在网页正中间」正是这个�?
          // 所以分几步写回：立刻、下一帧、以及两次延时（覆盖图片撑高的情况）�?
          await _restoreScroll(c, restore);
        } else if (_forceTopOnLoad || _userRefresh) {
          // 回顶同理：内容变�?变高都会让一�?scrollTo(0) 失效，多写几次�?
          await _scrollTopAndKeep(c);
        }

        // ⚠️ 这里原本无条件把 _savedHomeY 清成 -1，于是「从首页进帖子详情再
        // 返回」永远回不到原位�?—�?详情页自己的 onLoadStop 就已经把位置抹掉了�?
        // 现在只在**确实回到了首页信息流**且刚用它还原过时才清（需�?1）�?
        if (url != null && url.path == '/' && restore != null && restore > 0) {
          _savedHomeY = -1;
        }

        _forceTopOnLoad = false;
        _userRefresh = false;
      },
      onProgressChanged: (InAppWebViewController c, int p) {
        if (mounted) setState(() => _progress = p / 100);
      },
      onScrollChanged: (InAppWebViewController c, int x, int y) {
        _lastY = y.toDouble();
        final bool top = y <= 4;
        // 滚过 60px 就把浮动搜索胶囊收窄，回到顶部再展开。
        final bool shrink = y > 60;
        if ((top != _atTop || shrink != _searchCollapsed) && mounted) {
          setState(() {
            _atTop = top;
            _searchCollapsed = shrink;
          });
        }
      },
      onReceivedError: (InAppWebViewController c, WebResourceRequest req,
          WebResourceError err) {
        if (req.isForMainFrame ?? false) {
          if (mounted) setState(() => _failed = true);
          // 出错也必须把遮罩收掉，不然用户只能看到一块纯�?
          _forceTopOnLoad = false;
          _userRefresh = false;
          _endCoverWhenReady();
        }
      },
      shouldOverrideUrlLoading:
          (InAppWebViewController c, NavigationAction action) async {
        final WebUri? uri = action.request.url;
        if (uri == null) return NavigationActionPolicy.ALLOW;
        final String h = uri.host;
        // 站内与背景图虚拟主机留在 WebView，其余交给系统浏览器
        if (h == _host || h == 'fxlovewall.me') {
          // 需�?3：离开首页信息流去看某条帖子时，把当前滚动位置记下来，
          // 这样用户点返回能回到原来那条帖子的位置上�?
          // 只记一�?—�?从详情再跳别的帖子不该把首页的基准位置覆盖掉�?
          if (_path == '/' && uri.path.startsWith('/post/') && _savedHomeY < 0) {
            _savedHomeY = _lastY;
          }
          return NavigationActionPolicy.ALLOW;
        }
        await _openExternal(uri.toString());
        return NavigationActionPolicy.CANCEL;
      },
    );
  }

  /// 过渡遮罩（需�?4 / 5 / 11 / 19）�?
  ///
  /// 两种模式�?
  ///   · 整页遮罩（[_coverOverlay] == false）：底色**不透明**，保证刷新过程中
  ///     绝不露出未注入样式的原始网页（需�?11 / 19）�?
  ///   · 薄膜遮罩（[_coverOverlay] == true）：网页自己在响应（点分页、提�?
  ///     表单等不换地址的操作）时用。这时不能把页面擦掉，所以只在最上层
  ///     叠一层和背景同透明度的薄膜（需�?4）�?
  ///
  /// 两种模式下都铺用户设的背景图，透明度与设置相同（需�?5）�?
  Widget _buildCover() {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Uint8List? bg = _s.bgBytes;
    final double bgOpacity = _s.bgOpacity;

    // 薄膜模式：底色调成半透明（背景图自己带透明度，不再乘一次）
    final Widget base = ColoredBox(
      color: _coverOverlay
          ? cs.surface.withValues(alpha: 0.35)
          : cs.surface,
    );

    if (bg == null) {
      return base;
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        base,
        Opacity(
          opacity: bgOpacity.clamp(0.0, 1.0),
          child: Image.memory(
            bg,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }

  Widget _buildPullIndicator() {    final bool armed = _pull > 90;
    final double t = (_pull / 90).clamp(0.0, 1.0);
    return Positioned(
      top: 8,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Opacity(
          opacity: _pull > 0 ? (0.35 + 0.65 * t) : 0,
          child: Center(
            child: Transform.translate(
              offset: Offset(0, _pull * 0.35),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    AnimatedRotation(
                      turns: armed ? 0.5 : 0,
                      duration: FxMotion.fast,
                      curve: FxMotion.enter,
                      child: Icon(
                        Icons.arrow_downward,
                        size: 16,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedSwitcher(
                      duration: FxMotion.fast,
                      child: Text(
                        armed ? '松开刷新' : '下拉刷新',
                        key: ValueKey<bool>(armed),
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildError() {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.error_outline, size: 52, color: cs.onSurfaceVariant),
            const SizedBox(height: 16),
            const Text('页面加载失败',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text('请检查网络连接后重试。',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () {
                setState(() => _failed = false);
                _refreshPage();
              },
              child: const Text('重试'),
            ),
            if (_pagerText != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(_pagerText!,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}

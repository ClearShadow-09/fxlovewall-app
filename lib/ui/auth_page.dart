import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/fx_settings.dart';
import '../theme/fx_motion.dart';
import '../theme/fx_theme.dart';
import '../web/fx_auth.dart';
import 'widgets/fx_title_bar.dart';

/// 登录 / 注册页。
///
/// ## 为什么是原生而不是网页
///
/// 站点的 `/login` 是 Flask 服务端渲染的表单：白底、系统字体、没有圆角、
/// 输入框是浏览器默认样式。放进 WebView 里就是「手机浏览器打开了桌面网页」，
/// 用户要放大才能看清。原生重写之后可以跟着主题色、深色模式、字号设置一起走。
///
/// 但鉴权逻辑不能重写 —— CSRF、session 换发、Referer 校验都是站点的约束，
/// 所以这里只负责 **界面**，网络部分全部交给 [FxAuth]。
///
/// ## 设计取向
///
/// 参考的是 Telegram / Linear / Notion 那一类：一屏只有一个表单、没有装饰性
/// 插画、输入框用填充式而不是描边式（描边在一堆输入框堆叠时会显得杂乱），
/// 主按钮整宽、和输入框同宽同圆角。错误提示不弹 toast，就地显示在按钮上方
/// —— toast 会飘走，而用户需要它停在原地一边读一边改。
class AuthPage extends StatefulWidget {
  const AuthPage({
    super.key,
    required this.settings,
    required this.cookiesProvider,
    required this.onSetCookie,
    required this.onDone,
    this.onSkip,
    this.desktop = false,
    this.startInRegister = false,
    this.onCredentials,
  });

  final FxSettings settings;

  /// 交给 [FxAuth] 的当前 WebView cookie（见 fx_auth.dart 头部说明）。
  final Future<String> Function() cookiesProvider;

  /// [FxAuth] 拿到 Set-Cookie 后写回 WebView。
  final Future<void> Function(Uri url, String setCookie) onSetCookie;

  /// 登录成功，带着账号名回调。
  final ValueChanged<String?> onDone;

  /// 「先逛逛」。用户明确要求软性引导：可跳过、游客也能浏览。
  final VoidCallback? onSkip;

  final bool desktop;

  /// 从「注册」入口进来时直接打开注册表单。
  final bool startInRegister;

  /// 登录**校验通过**之后、关闭页面之前，把凭据交给宿主再处理一次。
  ///
  /// 桌面端保留这个回调，是因为站点登录成功后会换发一份带 HttpOnly 的
  /// session；原生请求拿到的 Set-Cookie 已经写回 WebView2 的 cookie jar，
  /// 但在 WebView 里再发一次同样的请求，能让浏览器自己确认会话状态，
  /// 避免原生 jar 和 WebView2 内核之间出现短暂不一致。
  final Future<void> Function(String user, String pass)? onCredentials;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  late bool _register = widget.startInRegister;

  final TextEditingController _user = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  final TextEditingController _pass2 = TextEditingController();

  final FocusNode _userFocus = FocusNode();
  final FocusNode _passFocus = FocusNode();
  final FocusNode _pass2Focus = FocusNode();

  bool _busy = false;
  bool _obscure = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    // 进页面直接聚焦账号框：桌面端用户惯于敲键盘就开始用，
    // 少一次点击就是少一次「这个空白页要干什么」的犹豫。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _userFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _pass2.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    _pass2Focus.dispose();
    super.dispose();
  }

  void _toggleMode() {
    setState(() {
      _register = !_register;
      _error = '';
      _pass.clear();
      _pass2.clear();
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final String user = _user.text.trim();
    final String pass = _pass.text;

    // 本地空值检查先做一遍：省一次往返，也让错误提示不用等网络
    if (user.isEmpty) {
      setState(() => _error = '请输入账号名。');
      _userFocus.requestFocus();
      return;
    }
    if (pass.isEmpty) {
      setState(() => _error = '请输入密码。');
      _passFocus.requestFocus();
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
    });

    final FxAuthResult r = _register
        ? await FxAuth.register(
            username: user,
            password: pass,
            password2: _pass2.text,
            cookiesProvider: widget.cookiesProvider,
            onSetCookie: widget.onSetCookie,
          )
        : await FxAuth.login(
            username: user,
            password: pass,
            cookiesProvider: widget.cookiesProvider,
            onSetCookie: widget.onSetCookie,
          );

    if (!mounted) return;

    if (r.registered) {
      // 注册成功站点只给一句「现在可以登录」，不会顺手把人登录进去。
      // 直接把表单切到登录态并保留账号名，密码留空让人重输 —— 比让用户
      // 自己回去找登录入口顺很多。
      setState(() {
        _busy = false;
        _register = false;
        _error = '';
        _pass.clear();
        _pass2.clear();
        _obscure = true;
      });
      _passFocus.requestFocus();
      _snack(r.message);
      return;
    }

    if (r.ok && r.loggedIn) {
      // 登录成功后 FxAuth 已通过 onSetCookie 把会话写回两端 WebView。
      // 这里给宿主一个Hook（可选），让它有机会在 reload 前做自己的收尾。
      await widget.onCredentials?.call(user, pass);
      if (!mounted) return;
      widget.onDone(user);
      return;
    }

    setState(() {
      _busy = false;
      _error = r.message.isEmpty ? '操作没有成功，请稍后再试。' : r.message;
    });
  }

  void _snack(String text) {
    if (text.isEmpty || !mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool dark = Theme.of(context).brightness == Brightness.dark;

    final Widget form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _brand(cs),
        const SizedBox(height: 26),
        Text(
          _register ? '创建账号' : '欢迎回来',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: cs.onSurface,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _register
              ? '不需要邮箱或手机号，普通用户看不到是谁发的帖子。'
              : '登录后可以发帖、点赞和收藏。',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.45,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 26),
        _field(
          cs: cs,
          controller: _user,
          focus: _userFocus,
          hint: '账号名',
          icon: Icons.person_outline_rounded,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _passFocus.requestFocus(),
        ),
        const SizedBox(height: 11),
        _field(
          cs: cs,
          controller: _pass,
          focus: _passFocus,
          hint: '密码',
          icon: Icons.lock_outline_rounded,
          obscure: _obscure,
          textInputAction:
              _register ? TextInputAction.next : TextInputAction.done,
          onSubmitted: (_) {
            if (_register) {
              _pass2Focus.requestFocus();
            } else {
              _submit();
            }
          },
          suffix: _eye(cs),
        ),
        if (_register) ...<Widget>[
          const SizedBox(height: 11),
          _field(
            cs: cs,
            controller: _pass2,
            focus: _pass2Focus,
            hint: '再输一次密码',
            icon: Icons.lock_outline_rounded,
            obscure: _obscure,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
          ),
        ],
        // 错误就地显示：不弹 toast（会飘走），不占位（没错误时不浪费高度，
        // 用 AnimatedSize 让它出现时是撑开而不是整页跳一下）
        AnimatedSize(
          duration: FxMotion.fast,
          curve: FxMotion.enter,
          alignment: Alignment.topCenter,
          child: _error.isEmpty
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(Icons.error_outline_rounded,
                          size: 15, color: cs.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _error,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: cs.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 20),
        _submitButton(cs),
        const SizedBox(height: 16),
        _switcher(cs),
        if (widget.onSkip != null) ...<Widget>[
          const SizedBox(height: 6),
          TextButton(
            onPressed: _busy ? null : widget.onSkip,
            style: TextButton.styleFrom(
              foregroundColor: cs.onSurfaceVariant,
              minimumSize: const Size.fromHeight(38),
            ),
            child: const Text('先逛逛，稍后再登录',
                style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ],
    );

    return Scaffold(
      // 卡片和页面同色就看不出边界了 —— 手机端把底色压深一档，
      // 白卡才有一层可辨认的「纸」的轮廓。桌面端底色本来就是窗口色，
      // 且右边还有一层外壳，不用再动。
      backgroundColor:
          widget.desktop ? cs.surface : cs.surfaceContainerLow,
      // 无边框窗口下没有系统标题栏可拖，顶部留一条可拖动带；
      // 右上角还要有最小化 / 最大化 / 关闭 —— 登录页是全屏原生页，
      // 之前只有拖动带没有按钮，用户反馈「关不掉也最小化不了」（m06510）。
      body: Stack(
        children: <Widget>[
          if (widget.desktop)
            const Positioned(
              left: 0,
              top: 0,
              right: 0,
              height: kFxTitleBarHeight,
              child: Row(
                children: <Widget>[
                  Expanded(child: _DesktopDragStrip()),
                  FxWindowButtons(),
                  SizedBox(width: 2),
                ],
              ),
            ),
          Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: widget.desktop ? 32 : 20,
                vertical: widget.desktop ? 28 : 24,
              ),
              child: _card(cs, dark, form),
            ),
          ),
        ],
      ),
    );
  }

  /// 表单外框。
  ///
  /// 桌面和手机都套同一张卡片 —— 之前手机端是裸表单直接铺在页面上，
  /// 和桌面端（白卡 + 发丝描边 + 淡投影）站在一起像两个产品。现在两端
  /// 共用一套：16 圆角、1px 描边、一层很淡的投影。手机端只是把内边距
  /// 和最大宽度收窄一点，让它在一屏里不显得空。
  Widget _card(ColorScheme cs, bool dark, Widget child) {
    final double maxWidth = widget.desktop ? 400 : 420;
    final Widget body = Padding(
      padding: EdgeInsets.fromLTRB(
        widget.desktop ? 34 : 24,
        widget.desktop ? 34 : 32,
        widget.desktop ? 34 : 24,
        widget.desktop ? 30 : 26,
      ),
      child: child,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: dark ? 0.7 : 0.55),
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              // 手机上没有窗口外框，投影太深会像一块浮在空中的板；
              // 收一半刚好够把卡片从底色上「托起来」。
              color: Colors.black
                  .withValues(alpha: dark ? 0.30 : (widget.desktop ? 0.05 : 0.035)),
              blurRadius: widget.desktop ? 28 : 22,
              offset: Offset(0, widget.desktop ? 10 : 6),
            ),
          ],
        ),
        child: body,
      ),
    );
  }

  Widget _brand(ColorScheme cs) {
    return Center(
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(13),
        ),
        alignment: Alignment.center,
        child: Text(
          '复',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: cs.primary,
            height: 1.0,
          ),
        ),
      ),
    );
  }

  Widget _eye(ColorScheme cs) {
    return IconButton(
      onPressed: () => setState(() => _obscure = !_obscure),
      icon: Icon(
        _obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        size: 17,
        color: cs.onSurfaceVariant,
      ),
      tooltip: _obscure ? '显示密码' : '隐藏密码',
      splashRadius: 18,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _field({
    required ColorScheme cs,
    required TextEditingController controller,
    required FocusNode focus,
    required String hint,
    required IconData icon,
    bool obscure = false,
    TextInputAction? textInputAction,
    ValueChanged<String>? onSubmitted,
    Widget? suffix,
  }) {
    return TextField(
      controller: controller,
      focusNode: focus,
      obscureText: obscure,
      enabled: !_busy,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      // 账号名不带空格（站点把空格当普通字符，但「 a」和「a」是两个账号，
      // 提示用户别踩）；密码原样收，不能替人 trim
      inputFormatters: hint == '账号名'
          ? <TextInputFormatter>[FilteringTextInputFormatter.deny(RegExp(r'\s'))]
          : null,
      style: TextStyle(fontSize: 14.5, color: cs.onSurface),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
        prefixIcon: Icon(icon, size: 18, color: cs.onSurfaceVariant),
        prefixIconConstraints: const BoxConstraints(minWidth: 44),
        suffixIcon: suffix,
        suffixIconConstraints: const BoxConstraints(minWidth: 42),
        filled: true,
        fillColor: cs.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(vertical: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fxRadius(context)),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fxRadius(context)),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(fxRadius(context)),
          borderSide: BorderSide(color: cs.primary, width: 1.4),
        ),
      ),
    );
  }

  Widget _submitButton(ColorScheme cs) {
    return SizedBox(
      height: 46,
      child: FilledButton(
        onPressed: _busy ? null : _submit,
        style: FilledButton.styleFrom(
          backgroundColor: cs.primary,
          foregroundColor: cs.onPrimary,
          disabledBackgroundColor: cs.primary.withValues(alpha: 0.5),
          disabledForegroundColor: cs.onPrimary.withValues(alpha: 0.8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(fxRadius(context)),
          ),
          textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
        ),
        child: _busy
            ? SizedBox(
                width: 17,
                height: 17,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(cs.onPrimary),
                ),
              )
            : Text(_register ? '注册' : '登录'),
      ),
    );
  }

  Widget _switcher(ColorScheme cs) {
    final String text = _register ? '已经有账号了？' : '还没有账号？';
    final String action = _register ? '去登录' : '创建一个';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Text(
          text,
          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
        ),
        TextButton(
          onPressed: _busy ? null : _toggleMode,
          style: TextButton.styleFrom(
            foregroundColor: cs.primary,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            action,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// 无边框窗口顶部的一条透明拖动带。
///
/// 登录页是全屏原生页，没有自绘标题栏覆盖在上面；不给一条拖动区的话，
/// 用户在登录页就完全没法移动窗口（只能先跳过登录）。
class _DesktopDragStrip extends StatelessWidget {
  const _DesktopDragStrip();

  static const MethodChannel _ch =
      MethodChannel('com.fxlovewall.app/window');

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) {
        _ch.invokeMethod<void>('startDrag').catchError((Object _) {});
      },
      child: const SizedBox.expand(),
    );
  }
}

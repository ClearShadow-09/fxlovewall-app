import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 原生的登录 / 注册 / 账号状态查询。
///
/// ## 为什么要「复用 WebView 的 Cookie」
///
/// 和 [FxLucky] 同一个坑：`dart:io` 的 `HttpClient` 有自己独立的 cookie jar，
/// 和 WebView 完全不通。用户在原生页登录成功后，如果这份 session 只留在
/// HttpClient 里，WebView 依然是未登录 —— 网页上点赞、收藏全都不认。
///
/// 所以这里做三件事：
///   1. 请求时带上 WebView 现有的 cookie；
///   2. 把每一个响应的 `Set-Cookie` 收进一个**短命的内存 jar**；
///   3. 全部结束后把 jar 里的 cookie 写回 WebView。
///
/// ## ⚠️ 三个实测得出的硬约束（少一个都会 400 或静默失败）
///
/// ### 1. 必须带 `Referer` 和 `Origin`
///
/// 站点用 Flask-WTF 的 CSRF 保护。只带 `csrf_token` 字段是不够的 ——
/// 缺这两个头时服务端直接 `400 BAD REQUEST`，且响应体只有 189 字节的
/// 错误页，看不出原因。curl 实测对照：
///
/// | Referer | 结果 |
/// |---|---|
/// | `https://www.fxlovewall.me/login` | 302 → `/`，登录成功 |
/// | `https://www.fxlovewall.me/favorites` | 302 → `/`，登录成功 |
/// | 不带 | **400** |
///
/// 也就是说 Referer **不要求**指向表单所在页，只要同源即可 —— 这条让
/// 「从任意页面调起登录」变得合法，不必先跳到 /login。
///
/// ### 2. GET /login 会换发一次 session，必须接住
///
/// csrf_token 是**绑在 session 上**的。`GET /login` 的响应里带
/// `Set-Cookie: session=eyJjc3JmX3Rva2VuIjoi...`（只含 csrf 的匿名会话），
/// 随后的 POST 必须用**这一份** session，否则校验不过。
/// 所以不能在 GET 之后直接拿 WebView 的旧 cookie 去 POST。
///
/// ### 3. POST 成功也会换发一次 session，同样必须写回
///
/// 登录成功的 302 带 `Set-Cookie: session=eyJ1c2VyX2lkIjo2MzR9...`。
/// 这一份才是「已登录」的会话，漏了它等于白登录。
///
/// ## 错误语义
///
/// 站点所有业务错误都是 **HTTP 200 + `<div class="flash">文案</div>`**，
/// 不是 4xx。所以判定成败看「有没有 flash」以及「flash 说了什么」，
/// 而不是看状态码。
class FxAuth {
  FxAuth._();

  static const String host = 'www.fxlovewall.me';
  static const String _base = 'https://$host';

  /// 站点对 UA 没做严格校验，但用浏览器的 UA 最稳（某些中间层会根据 UA
  /// 决定要不要走 WAF）。这一串与桌面 Chrome 一致。
  static const String _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// 登录。
  static Future<FxAuthResult> login({
    required String username,
    required String password,
    required Future<String> Function() cookiesProvider,
    required Future<void> Function(Uri url, String setCookie) onSetCookie,
  }) async {
    return _submit(
      path: '/login',
      fields: <String, String>{
        'username': username,
        'password': password,
      },
      cookiesProvider: cookiesProvider,
      onSetCookie: onSetCookie,
    );
  }

  /// 注册。
  ///
  /// 注意字段是 `password2`（不是 `confirm`），且**没有** email / 手机号。
  /// 成功后站点 302 到 `/login` 并带一句 flash「注册成功，现在可以登录。」，
  /// 所以这里成功后不会自动变成已登录状态 —— 由调用方引导去登录。
  static Future<FxAuthResult> register({
    required String username,
    required String password,
    required String password2,
    required Future<String> Function() cookiesProvider,
    required Future<void> Function(Uri url, String setCookie) onSetCookie,
  }) async {
    if (username.trim().length < 3 || username.trim().length > 20) {
      return const FxAuthResult(
        ok: false,
        message: '账号名长度需要在 3～20 个字符之间。',
      );
    }
    if (password.length < 8 || password.length > 72) {
      return const FxAuthResult(ok: false, message: '密码长度需要在 8～72 个字符之间。');
    }
    if (password != password2) {
      return const FxAuthResult(ok: false, message: '两次输入的密码不一致。');
    }
    return _submit(
      path: '/register',
      fields: <String, String>{
        'username': username,
        'password': password,
        'password2': password2,
      },
      cookiesProvider: cookiesProvider,
      onSetCookie: onSetCookie,
    );
  }

  /// 查当前账号状态。[username] 为 null 表示未登录。
  ///
  /// 判据和网页侧 `isLoggedIn` 完全一致：页面里有没有
  /// `<form ... action="/logout">`。账号名从紧挨着它的
  /// `<span class="muted">已登录：xxx</span>` 里取。
  static Future<FxAccount> fetchAccount({
    required Future<String> Function() cookiesProvider,
    required Future<void> Function(Uri url, String setCookie) onSetCookie,
  }) async {
    final _Jar jar = _Jar(await cookiesProvider());
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final _Page page = await _get(client, jar, '/');
      for (final String c in page.setCookies) {
        await onSetCookie(Uri.parse(_base), c);
      }
      if (!page.html.contains('action="/logout"')) {
        return const FxAccount(loggedIn: false, username: null);
      }
      final RegExpMatch? m =
          RegExp(r'已登录[：:]\s*([^<\s]{1,40})').firstMatch(page.html);
      return FxAccount(loggedIn: true, username: m?.group(1));
    } catch (_) {
      return const FxAccount(loggedIn: false, username: null);
    } finally {
      client.close(force: true);
    }
  }

  /// 退出登录（`POST /logout`，同样需要 CSRF token）。
  ///
  /// 和登录反着来：这次 token 要从**当前这个已登录页面**里取
  /// （站点在每个页面都埋了 logout 表单，自带 token）。
  static Future<bool> logout({
    required Future<String> Function() cookiesProvider,
    required Future<void> Function(Uri url, String setCookie) onSetCookie,
  }) async {
    final _Jar jar = _Jar(await cookiesProvider());
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final _Page page = await _get(client, jar, '/');
      for (final String c in page.setCookies) {
        await onSetCookie(Uri.parse(_base), c);
      }
      final RegExpMatch? m = RegExp(
        r'action="/logout"(?:.|\n)*?name="csrf_token"\s+value="([^"]+)"',
      ).firstMatch(page.html);
      final String? token = m?.group(1);
      if (token == null) return false;

      final HttpClientRequest req = await client.postUrl(Uri.parse('$_base/logout'));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.contentTypeHeader,
          'application/x-www-form-urlencoded');
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      req.headers.set('Origin', _base);
      req.headers.set('Referer', '$_base/');
      if (jar.header.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, jar.header);
      }
      req.write('csrf_token=${Uri.encodeQueryComponent(token)}');
      final HttpClientResponse resp = await req.close();
      await _absorb(resp, jar, onSetCookie);
      await resp.drain<void>();
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  // ------------------------------------------------------------------ 内部

  static Future<FxAuthResult> _submit({
    required String path,
    required Map<String, String> fields,
    required Future<String> Function() cookiesProvider,
    required Future<void> Function(Uri url, String setCookie) onSetCookie,
  }) async {
    final _Jar jar = _Jar(await cookiesProvider());
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      // 1) 取表单页：拿 csrf token，并把这次 GET 换发的 session 接住
      final _Page page = await _get(client, jar, path);
      for (final String c in page.setCookies) {
        await onSetCookie(Uri.parse(_base), c);
      }
      final RegExpMatch? m = RegExp(
        r'name="csrf_token"\s+value="([^"]+)"',
      ).firstMatch(page.html);
      final String? token = m?.group(1);
      if (token == null) {
        return const FxAuthResult(
          ok: false,
          message: '连不上服务器，请检查网络后重试。',
        );
      }

      // 2) 提交
      final Uri url = Uri.parse('$_base$path');
      final HttpClientRequest req = await client.postUrl(url);
      // 不跟随 302：成功与否要看 302 的 Location，跟过去就丢失了这条信息
      req.followRedirects = false;
      req.headers.set(HttpHeaders.contentTypeHeader,
          'application/x-www-form-urlencoded');
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      req.headers.set('Origin', _base);
      req.headers.set('Referer', '$_base$path');
      if (jar.header.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, jar.header);
      }
      final Map<String, String> all = <String, String>{
        'csrf_token': token,
        ...fields,
      };
      req.write(all.entries
          .map((MapEntry<String, String> e) =>
              '${e.key}=${Uri.encodeQueryComponent(e.value)}')
          .join('&'));

      final HttpClientResponse resp = await req.close();
      await _absorb(resp, jar, onSetCookie);
      final String body = await resp.transform(utf8.decoder).join();
      final int code = resp.statusCode;
      final String? location = resp.headers.value(HttpHeaders.locationHeader);

      // 3) 判读
      if (code == 400) {
        // CSRF 校验失败：极罕见（jar 没接住 / 服务端换盐），但要说人话
        return const FxAuthResult(
          ok: false,
          message: '会话已过期，请重新提交一次。',
        );
      }
      if (code >= 300 && code < 400) {
        final bool toLogin = (location ?? '').contains('/login');
        if (path == '/login') {
          // 登录成功的 302 目标是 `/`；跳回 /login 说明没成功
          return FxAuthResult(
            ok: !toLogin,
            message: toLogin ? '账号名或密码不正确。' : '',
            loggedIn: !toLogin,
            registered: false,
          );
        }
        // 注册成功：302 → /login
        return const FxAuthResult(
          ok: true,
          message: '注册成功，现在可以登录。',
          registered: true,
        );
      }

      // 4) 200：站点用 flash 表达错误
      final String flash = _flashOf(body);
      return FxAuthResult(
        ok: false,
        message: flash.isNotEmpty ? flash : '操作没有成功，请稍后再试。',
      );
    } catch (e) {
      return const FxAuthResult(
        ok: false,
        message: '网络好像开小差了，请再试一次。',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 抽出 `<div class="flash">...</div>` 的纯文本。
  static String _flashOf(String html) {
    final RegExpMatch? m =
        RegExp(r'<div class="flash">([\s\S]*?)</div>').firstMatch(html);
    if (m == null) return '';
    return m
        .group(1)!
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static Future<_Page> _get(HttpClient client, _Jar jar, String path) async {
    final HttpClientRequest req = await client.getUrl(Uri.parse('$_base$path'));
    req.followRedirects = false;
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set('Accept-Language', 'zh-CN,zh;q=0.9');
    if (jar.header.isNotEmpty) {
      req.headers.set(HttpHeaders.cookieHeader, jar.header);
    }
    final HttpClientResponse resp = await req.close();
    final List<String> setCookies =
        resp.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
    jar.absorb(setCookies);
    final String html = await resp.transform(utf8.decoder).join();
    return _Page(html: html, setCookies: setCookies);
  }

  static Future<void> _absorb(
    HttpClientResponse resp,
    _Jar jar,
    Future<void> Function(Uri, String) onSetCookie,
  ) async {
    final List<String> setCookies =
        resp.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
    jar.absorb(setCookies);
    for (final String c in setCookies) {
      await onSetCookie(Uri.parse(_base), c);
    }
  }
}

/// 一次性的 cookie 罐子。
///
/// 只需要处理 `name=value` 这一层 —— 站点下发的都是
/// `session=...; Secure; HttpOnly; Path=/; SameSite=Lax`，没用到 Domain/Path 匹配。
class _Jar {
  _Jar(String initial) {
    if (initial.isEmpty) return;
    for (final String part in initial.split(';')) {
      final String p = part.trim();
      if (p.isEmpty) continue;
      final int eq = p.indexOf('=');
      if (eq <= 0) continue;
      _map[p.substring(0, eq)] = p.substring(eq + 1);
    }
  }

  final Map<String, String> _map = <String, String>{};

  void absorb(List<String> setCookies) {
    for (final String raw in setCookies) {
      final String pair = raw.split(';').first.trim();
      final int eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final String name = pair.substring(0, eq).trim();
      final String value = pair.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      if (value.isEmpty || value == 'deleted') {
        _map.remove(name);
      } else {
        _map[name] = value;
      }
    }
  }

  String get header =>
      _map.entries.map((MapEntry<String, String> e) => '${e.key}=${e.value}').join('; ');
}

class _Page {
  const _Page({required this.html, required this.setCookies});

  final String html;
  final List<String> setCookies;
}

/// 登录 / 注册的结果。
class FxAuthResult {
  const FxAuthResult({
    required this.ok,
    required this.message,
    this.loggedIn = false,
    this.registered = false,
  });

  final bool ok;

  /// 失败时的提示；成功且无话可说时是空串。
  final String message;

  /// 仅登录用：这次操作之后是否真的处于已登录状态。
  final bool loggedIn;

  /// 仅注册用：账号是否已创建成功（成功后仍需要用户去登录）。
  final bool registered;
}

/// 当前账号状态。
class FxAccount {
  const FxAccount({required this.loggedIn, required this.username});

  final bool loggedIn;
  final String? username;
}

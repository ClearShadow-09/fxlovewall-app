import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_prompts.dart';

/// 抓取失败时给用户看的话。
class FxScrapeException implements Exception {
  const FxScrapeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一次抓取的结果。
class AiScrapeResult {
  const AiScrapeResult({
    required this.posts,
    required this.matched,
    required this.pages,
    required this.capped,
  });

  /// 真正要喂给 AI 的帖子（已截断、已按上限裁剪）。
  final List<AiPostBrief> posts;

  /// 落在用户给定范围内的帖子总数。
  final int matched;

  /// 实际抓了几个页面。
  final int pages;

  /// 是否因为条数上限而丢了一部分。
  final bool capped;
}

/// 站点抓取器：带 cookie 抓首页 HTML，解析出帖子列表。
///
/// ## 为什么是「抓 HTML」而不是调接口
///
/// 站点是 Flask + Flask-WTF 服务端渲染，没有开放任何 JSON API，
/// 帖子只存在于渲染好的 HTML 里。所以这里做的是解析器，不是客户端。
///
/// ## 关于分页
///
/// 实测首页 `/?q=&sort=latest` 会把**全部**帖子一次性吐出来
/// （961 条，编号从 #11 到 #1104），页面上没有任何分页链接，
/// `page=N` 参数也不生效 —— 所以正常情况下抓一页就够了。
/// 这里仍然保留了「发现分页链接就继续抓」的逻辑：站点哪天加了分页，
/// 这个工具不需要改；并且用「这一页的首条编号和上一页相同就停」兜底，
/// 免得在参数被忽略时空转。
///
/// ## 为什么解析写得这么宽松
///
/// 页面结构随时可能改。每一处都用「主选择器 + 备用选择器」，
/// 并且解析不出东西时抛可读的异常，而不是静默返回空列表 ——
/// 空列表会让用户以为「这个范围内没有帖子」，比报错更糟。
class AiScraper {
  AiScraper({required this.cookiesProvider, this.baseUrl = 'https://www.fxlovewall.me'});

  /// 当前 WebView 里的本站 cookie，形如 `a=1; b=2`。
  final Future<String> Function() cookiesProvider;

  final String baseUrl;

  /// 站点对 UA 很敏感：默认的 `Dart/3.x` 会被当成爬虫直接 400。
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// 最多抓几页。站点目前一页就是全部，这个上限只是防止分页出现后失控。
  static const int _maxPages = 8;

  /// 最多喂给 AI 多少条帖子。
  ///
  /// 按每条截断后 200 字符算，60 条最坏约 1.2 万字符；
  /// 再多就明显是在烧钱，而且总结质量反而下降（模型抓不住重点）。
  static const int maxPosts = 60;

  /// 单条正文的截断长度（字符，不是字节）。
  static const int bodyLimit = 200;

  static const Duration _timeout = Duration(seconds: 25);

  /// 抓取并按范围过滤。
  ///
  /// [fromId]/[toId] 是编号范围（闭区间，含两端）；
  /// [fromDate]/[toDate] 是日期范围（闭区间，按天算）。
  /// 两种可以只给一种，也可以都不给（不筛选，只取最新的 [maxPosts] 条）。
  Future<AiScrapeResult> fetch({
    int? fromId,
    int? toId,
    DateTime? fromDate,
    DateTime? toDate,
    void Function(String message)? onProgress,
  }) async {
    final String cookie = (await cookiesProvider()).trim();
    if (cookie.isEmpty) {
      throw const FxScrapeException('没有拿到本站的登录信息，请先登录后再总结。');
    }

    final Map<int, AiPostBrief> byId = <int, AiPostBrief>{};
    int pages = 0;
    int? lastFirstId;

    for (int page = 1; page <= _maxPages; page++) {
      onProgress?.call(pages == 0 ? '正在抓取帖子…' : '正在抓取第 $page 页…');
      final String html = await _get(_pageUrl(page));

      // 站点把业务错误放在 HTTP 200 里，必须先看这一段。
      final String? flash = _flashOf(html);
      if (flash != null && flash.isNotEmpty) {
        throw FxScrapeException('站点返回了提示：$flash');
      }
      if (!_looksLoggedIn(html)) {
        throw const FxScrapeException('请先登录后再总结。');
      }

      final List<AiPostBrief> found = _parse(html);
      pages++;
      if (found.isEmpty) {
        if (pages == 1) {
          throw const FxScrapeException(
            '没能从页面上解析出任何帖子，站点页面结构可能已经变了。',
          );
        }
        break;
      }

      final int firstId = found.first.id;
      for (final AiPostBrief p in found) {
        byId[p.id] = p;
      }

      // 分页参数被忽略时，第一页和第二页会返回同一批数据 —— 立刻停。
      if (lastFirstId != null && firstId == lastFirstId) break;
      lastFirstId = firstId;

      if (!_hasNextPage(html, page)) break;
    }

    final List<AiPostBrief> all = byId.values.toList()
      ..sort((AiPostBrief a, AiPostBrief b) => b.id.compareTo(a.id));

    final List<AiPostBrief> matched = all.where((AiPostBrief p) {
      if (fromId != null && p.id < fromId) return false;
      if (toId != null && p.id > toId) return false;
      if (fromDate != null && p.createdAt.isBefore(_dayStart(fromDate))) {
        return false;
      }
      if (toDate != null && p.createdAt.isAfter(_dayEnd(toDate))) return false;
      return true;
    }).toList();

    if (matched.isEmpty) {
      throw const FxScrapeException('这个范围内没有找到帖子。');
    }

    final bool capped = matched.length > maxPosts;
    final List<AiPostBrief> picked = capped ? matched.sublist(0, maxPosts) : matched;

    return AiScrapeResult(
      posts: picked,
      matched: matched.length,
      pages: pages,
      capped: capped,
    );
  }

  String _pageUrl(int page) {
    // `sort=latest` 保证按时间倒序；`q=` 留空表示不过滤关键词。
    final String base = '$baseUrl/?q=&sort=latest';
    return page <= 1 ? base : '$base&page=$page';
  }

  Future<String> _get(String url) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = _timeout;
    try {
      final HttpClientRequest req = await client.getUrl(Uri.parse(url));
      // 这三个头缺一个站点就回 400 —— 是 fx_auth.dart 实测出来的结论。
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      req.headers.set(HttpHeaders.refererHeader, '$baseUrl/');
      req.headers.set('Origin', baseUrl);
      req.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml');
      req.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9');
      req.headers.set(HttpHeaders.cookieHeader, (await cookiesProvider()).trim());

      final HttpClientResponse resp = await req.close().timeout(_timeout);
      final String body = await resp
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      if (resp.statusCode != 200) {
        throw FxScrapeException('抓取页面失败（HTTP ${resp.statusCode}）。');
      }
      return body;
    } on FxScrapeException {
      rethrow;
    } on TimeoutException {
      throw const FxScrapeException('抓取超时了，站点可能没响应，请稍后再试。');
    } on SocketException catch (e) {
      throw FxScrapeException('连不上站点：${e.osError?.errorCode ?? e.message}');
    } finally {
      client.close(force: true);
    }
  }

  /// 站点的业务错误：HTTP 200 + `<div class="flash">文案</div>`。
  static String? _flashOf(String html) {
    final RegExpMatch? m =
        RegExp(r'<div[^>]*class="[^"]*\bflash\b[^"]*"[^>]*>([\s\S]*?)</div>')
            .firstMatch(html);
    if (m == null) return null;
    return _plain(m.group(1) ?? '');
  }

  /// 是否已登录。
  ///
  /// 判据取自 fx_auth.dart：登录后导航里会出现退出表单；未登录时是
  /// 「登录 / 注册」两个链接。两者都检查一遍，避免站点改版后误判。
  static bool _looksLoggedIn(String html) {
    if (html.contains('action="/logout"') || html.contains('href="/logout"')) {
      return true;
    }
    return !html.contains('href="/login"') && !html.contains('action="/login"');
  }

  /// 页面里有没有指向下一页的链接。
  static bool _hasNextPage(String html, int current) {
    for (final RegExpMatch m
        in RegExp(r'href="([^"]*[?&]page=(\d+)[^"]*)"').allMatches(html)) {
      final int? n = int.tryParse(m.group(2) ?? '');
      if (n != null && n > current) return true;
    }
    return false;
  }

  /// 从 HTML 里解析出全部帖子卡片。
  static List<AiPostBrief> _parse(String html) {
    final List<AiPostBrief> out = <AiPostBrief>[];
    // 主选择器是 `article.card.post`；这里放宽到「任何带 post 类的 article」，
    // 站点给卡片加别的类名时也能抓到。
    final RegExp card = RegExp(
      r'<article[^>]*class="[^"]*\bpost\b[^"]*"[^>]*>([\s\S]*?)</article>',
    );
    for (final RegExpMatch m in card.allMatches(html)) {
      final AiPostBrief? p = _parseCard(m.group(1) ?? '');
      if (p != null) out.add(p);
    }
    return out;
  }

  static AiPostBrief? _parseCard(String card) {
    final int? id = _idOf(card);
    if (id == null) return null;

    final DateTime? time = _timeOf(card);
    if (time == null) return null;

    final String text = _bodyOf(card);
    if (text.isEmpty) return null;

    final String date =
        '${time.year.toString().padLeft(4, '0')}-'
        '${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')}';

    return AiPostBrief(
      id: id,
      date: date,
      text: _clip(text),
      createdAt: time,
    );
  }

  /// 编号：主选 `<strong>匿名 #1104</strong>`，备用取分享表单 / 详情链接里的 id。
  static int? _idOf(String card) {
    final RegExpMatch? strong =
        RegExp(r'<strong>[\s\S]{0,80}?#(\d{1,9})\s*</strong>').firstMatch(card);
    if (strong != null) return int.tryParse(strong.group(1)!);

    final RegExpMatch? share =
        RegExp(r'action="/post/(\d{1,9})/share"').firstMatch(card);
    if (share != null) return int.tryParse(share.group(1)!);

    final RegExpMatch? link =
        RegExp(r'href="/post/(\d{1,9})"').firstMatch(card);
    if (link != null) return int.tryParse(link.group(1)!);

    return null;
  }

  /// 时间：`<span>2026-12-18 23:04:16</span>`，秒可能没有。
  static DateTime? _timeOf(String card) {
    final RegExpMatch? m = RegExp(
      r'(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2}))?',
    ).firstMatch(card);
    if (m == null) return null;
    return DateTime(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.tryParse(m.group(6) ?? '0') ?? 0,
    );
  }

  /// 正文：取 `post-content` 那一段，去标签、去多余空白。
  ///
  /// 不用「到第一个 `</div>` 为止」这种懒匹配 —— 正文里将来完全可能嵌一层
  /// div，那样会截掉后半段。这里取到下一个 `post-fold-toggle` / `post-actions`
  /// 为止，两者都不存在时退回整张卡片。
  static String _bodyOf(String card) {
    final RegExpMatch? open =
        RegExp(r'<div[^>]*class="[^"]*\bpost-content\b[^"]*"[^>]*>').firstMatch(card);
    String raw = card;
    if (open != null) {
      final int start = open.end;
      int end = card.length;
      for (final RegExp boundary in <RegExp>[
        RegExp(r'<button[^>]*class="[^"]*post-fold-toggle'),
        RegExp(r'<div[^>]*class="[^"]*post-actions'),
      ]) {
        final RegExpMatch? b = boundary.firstMatch(card.substring(start));
        if (b != null) end = start + b.start;
      }
      raw = card.substring(start, end);
    }
    // 卡片上剩下的元信息（编号、时间、按钮文字）一律不要。
    raw = raw
        .replaceAll(RegExp(r'<div[^>]*class="[^"]*post-meta[^"]*"[\s\S]*?</div>'), '')
        .replaceAll(RegExp(r'<form[\s\S]*?</form>'), '');
    return _plain(raw);
  }

  /// HTML 片段 → 纯文本。
  static String _plain(String html) {
    String s = html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|li)>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    s = _unescape(s);
    s = s.replaceAll('\u00a0', ' ');
    s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
    s = s.replaceAll(RegExp(r'\s*\n\s*'), '\n');
    return s.trim();
  }

  /// 只解最常见的实体；数字实体单独处理。
  static String _unescape(String s) {
    String out = s
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&');
    out = out.replaceAllMapped(
      RegExp(r'&#(\d{1,7});'),
      (Match m) {
        final int? code = int.tryParse(m.group(1)!);
        if (code == null || code < 0 || code > 0x10FFFF) return '';
        return String.fromCharCode(code);
      },
    );
    return out;
  }

  /// 截断到 [bodyLimit] 字符以内（按字符数算，不是字节）。
  static String _clip(String text) {
    final List<int> runes = text.runes.toList();
    if (runes.length <= bodyLimit) return text;
    // 留一格给省略号，保证总长不超过上限。
    return '${String.fromCharCodes(runes.take(bodyLimit - 1))}…';
  }

  static DateTime _dayStart(DateTime d) =>
      DateTime(d.year, d.month, d.day);

  static DateTime _dayEnd(DateTime d) =>
      DateTime(d.year, d.month, d.day, 23, 59, 59, 999);
}

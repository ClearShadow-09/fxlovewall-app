import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'ai_config.dart';

/// 一次请求失败时给用户看的东西。
class AiFailure implements Exception {
  const AiFailure(this.message, {this.status, this.reason = ''});

  /// 已经整理成人话的说明。
  final String message;

  /// HTTP 状态码；没拿到响应时为 null。
  final int? status;

  /// 服务端返回的原文（message / error 字段）。
  final String reason;

  @override
  String toString() => message;
}

/// 「测试连接」的结果。
class AiPingResult {
  const AiPingResult.ok(this.latencyMs)
      : failure = null,
        ok = true;

  const AiPingResult.failed(this.failure)
      : latencyMs = 0,
        ok = false;

  final bool ok;

  /// 从发出请求到流结束一共多少毫秒。
  final int latencyMs;

  final AiFailure? failure;
}

/// 流式请求的句柄。
///
/// 之所以要把句柄交回调用方：用户随时可能点「停止生成」，
/// 而唯一能真正掐断一次请求的动作就是关掉 `HttpClient`。
class AiStream {
  AiStream._(this._client, this.done);

  final HttpClient _client;

  /// 请求彻底结束（正常收完 / 报错 / 被中断）时完成。
  /// 失败时这个 future 会带着 [AiFailure] 完成，调用方需要 await 它才能拿到错误。
  final Future<void> done;

  bool _closed = false;

  /// 中断请求。中断后不会再有任何增量回调。
  void stop() {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
  }
}

/// AI 服务的最小客户端：一条测试请求 + 一条流式对话。
///
/// ## 为什么只用 dart:io
///
/// 工程里没有 `http` 依赖，而 `HttpClient` 暴露的就是字节流，
/// SSE 可以直接在流上按行切，不必再包一层。
///
/// ## 为什么两套协议放在同一个方法里
///
/// OpenAI 兼容接口和 Anthropic 原生接口的差别只有三处：鉴权头、
/// system 放哪、增量文本在哪个字段。剩下的（按行缓冲 `data:`、
/// 读错误体、判状态码）完全一样，拆成两个类只会让两边各改各的。
class AiClient {
  AiClient(this.config);

  final AiConfig config;

  static const Duration _timeout = Duration(seconds: 90);

  /// 发一条只有「1」的极短请求，确认配置能用。
  ///
  /// 故意不设 max_tokens：不少兼容接口对过小的上限直接返回 400，
  /// 而「1」这个输入本身已经短到几乎不花钱。
  Future<AiPingResult> ping() async {
    final Stopwatch sw = Stopwatch()..start();
    try {
      final AiStream s = stream(
        system: '',
        history: const <Map<String, String>>[],
        user: '1',
        onDelta: (_) {},
      );
      await s.done;
      sw.stop();
      return AiPingResult.ok(sw.elapsedMilliseconds);
    } on AiFailure catch (e) {
      return AiPingResult.failed(e);
    } catch (e) {
      return AiPingResult.failed(AiFailure('请求没有发出去：$e'));
    }
  }

  /// 发起一次流式对话。
  ///
  /// [system] 必须放在最前面且每次都不变 —— 服务端的 prompt cache 是按前缀
  /// 匹配的，前缀不动才谈得上命中。[history] 是之前的往来，不含本轮 [user]。
  AiStream stream({
    required String system,
    required List<Map<String, String>> history,
    required String user,
    required void Function(String delta) onDelta,
    void Function(String full)? onDone,
    int? maxTokens,
  }) {
    final HttpClient client = HttpClient()
      ..connectionTimeout = _timeout;
    final Completer<void> finished = Completer<void>();

    Future<void> run() async {
      try {
        final HttpClientRequest req = await client
            .postUrl(Uri.parse(config.chatEndpoint))
            .timeout(_timeout);
        req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
        req.headers.set(HttpHeaders.userAgentHeader, 'fxlovewall-ai/1.3.0');
        if (config.protocol == AiProtocol.anthropic) {
          req.headers.set('x-api-key', config.apiKey.trim());
          req.headers.set('anthropic-version', '2023-06-01');
        } else {
          req.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer ${config.apiKey.trim()}',
          );
        }
        req.add(utf8.encode(jsonEncode(_body(system, history, user, maxTokens))));

        final HttpClientResponse resp = await req.close().timeout(_timeout);
        if (resp.statusCode != 200) {
          // 非 200 时服务端给的是 JSON 错误体而不是 SSE，
          // 必须整段读完才能拿到 message 原文。
          final String text = await resp.transform(utf8.decoder).join();
          throw AiFailure(
            _describe(resp.statusCode, text),
            status: resp.statusCode,
            reason: _reasonOf(text),
          );
        }

        final StringBuffer full = StringBuffer();
        await for (final String line
            in resp.transform(utf8.decoder).transform(const LineSplitter())) {
          if (!line.startsWith('data:')) continue;
          final String payload = line.substring(5).trim();
          if (payload.isEmpty) continue;
          if (payload == '[DONE]') break;
          final String? delta = _deltaOf(payload);
          if (delta == null || delta.isEmpty) continue;
          full.write(delta);
          onDelta(delta);
        }
        onDone?.call(full.toString());
      } on AiFailure {
        rethrow;
      } on TimeoutException {
        throw const AiFailure('请求超时了，服务商没有响应，请稍后再试。');
      } on SocketException catch (e) {
        throw AiFailure('连不上服务商：${e.osError?.errorCode ?? e.message}');
      } catch (e) {
        throw AiFailure('请求没有发出去：$e');
      } finally {
        client.close(force: true);
        if (!finished.isCompleted) finished.complete();
      }
    }

    // 错误既要留给调用方（通过 done 抛出），又不能在没人听的时候
    // 变成 zone 里的未捕获异常 —— 所以这里挂一个空监听，再把原 future 交出去。
    final Future<void> future = run();
    unawaited(future.catchError((Object _) {}));

    return AiStream._(client, future);
  }

  Map<String, dynamic> _body(
    String system,
    List<Map<String, String>> history,
    String user,
    int? maxTokens,
  ) {
    final List<Map<String, String>> turns = <Map<String, String>>[
      ...history,
      <String, String>{'role': 'user', 'content': user},
    ];

    if (config.protocol == AiProtocol.anthropic) {
      // Anthropic 的 system 是顶层字段，不是一条 message。
      return <String, dynamic>{
        'model': config.model.trim(),
        'max_tokens': maxTokens ?? 1024,
        'system': system,
        'messages': turns,
        'stream': true,
      };
    }

    final List<Map<String, String>> messages = <Map<String, String>>[];
    if (system.isNotEmpty) {
      messages.add(<String, String>{'role': 'system', 'content': system});
    }
    messages.addAll(turns);
    final Map<String, dynamic> body = <String, dynamic>{
      'model': config.model.trim(),
      'messages': messages,
      'stream': true,
    };
    if (maxTokens != null) body['max_tokens'] = maxTokens;
    return body;
  }

  /// 从一条 SSE 载荷里取出增量文本；不认识的结构返回 null。
  static String? _deltaOf(String payload) {
    final Object? decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      // 兼容接口偶尔会在流里夹一行非 JSON（比如 keep-alive 注释），
      // 把它当成「这一行没有内容」而不是整条请求失败。
      return null;
    }
    if (decoded is! Map) return null;
    final Map<String, dynamic> j = decoded.cast<String, dynamic>();
    if (j['error'] != null) {
      final String reason = _reasonOf(payload);
      throw AiFailure('服务商返回了错误：$reason', reason: reason);
    }

    final Object? choices = j['choices'];
    if (choices is List && choices.isNotEmpty) {
      final Object? first = choices.first;
      if (first is! Map) return null;
      final Object? delta = first['delta'];
      if (delta is Map) {
        final Object? c = delta['content'];
        if (c is String) return c;
      }
      // 个别兼容接口把正文放在 message 而不是 delta 里。
      final Object? msg = first['message'];
      if (msg is Map) {
        final Object? c = msg['content'];
        if (c is String) return c;
      }
      return null;
    }

    // Anthropic：content_block_delta → delta.text
    if (j['type'] == 'content_block_delta') {
      final Object? delta = j['delta'];
      if (delta is Map) {
        final Object? t = delta['text'];
        if (t is String) return t;
      }
    }
    return null;
  }

  /// 服务端错误体里的可读原文。
  static String _reasonOf(String body) {
    try {
      final Object? j = jsonDecode(body);
      if (j is Map) {
        final Object? err = j['error'];
        if (err is Map) {
          final Object? m = err['message'] ?? err['msg'];
          if (m is String && m.isNotEmpty) return m;
        }
        if (err is String && err.isNotEmpty) return err;
        final Object? m = j['message'] ?? j['detail'];
        if (m is String && m.isNotEmpty) return m;
      }
    } catch (_) {
      // 响应体不是 JSON（比如网关的 HTML 错误页），下面按纯文本兜底。
    }
    final String flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length > 200 ? '${flat.substring(0, 200)}…' : flat;
  }

  /// 把状态码 + 原文拼成一句用户看得懂的话。
  static String _describe(int status, String body) {
    final String reason = _reasonOf(body);
    final String head = switch (status) {
      400 => '请求被拒绝（HTTP 400）',
      401 => 'API Key 无效或已过期（HTTP 401）',
      402 => '账户余额不足（HTTP 402）',
      403 => '没有访问这个模型的权限（HTTP 403）',
      404 => '接口地址或模型名不存在（HTTP 404）',
      429 => '请求太频繁或额度已用尽（HTTP 429）',
      500 || 502 || 503 || 504 => '服务商出错了（HTTP $status）',
      _ => '请求失败（HTTP $status）',
    };
    return reason.isEmpty ? '$head。' : '$head：$reason';
  }
}

/// 只在异常分支打日志，避免正常路径刷屏。
void aiLog(Object error, StackTrace stack) {
  debugPrint('AI 工具箱异常：$error');
  debugPrint('$stack');
}

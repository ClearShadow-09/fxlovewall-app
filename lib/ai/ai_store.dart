import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_config.dart';

/// 一条消息。
class AiMessage {
  const AiMessage({
    required this.role,
    required this.content,
    required this.createdAt,
    this.fillPost = false,
    this.task = false,
  });

  /// `user` 或 `assistant`。
  final String role;

  final String content;

  /// 毫秒时间戳。
  final int createdAt;

  /// 这条 AI 消息下方要不要显示「一键去发帖」。
  ///
  /// 只有辅助创作生成的消息带这个标记；普通对话和总结不带 ——
  /// 总结出来的要点贴到墙上没有意义。
  final bool fillPost;

  /// 这条消息是不是「一次性任务」（总结 / 辅助创作）的一部分。
  ///
  /// 任务消息**不进后续对话的上下文**：总结那次请求真正发出去的是
  /// 一大段帖子原文，而界面上只留了一句「总结 #100–#200」。
  /// 把这句话当成历史发回去，模型既看不到原文、又被灌了一句假上文，
  /// 只会让下一轮回答跑偏，还白花 token。
  final bool task;

  bool get isUser => role == 'user';

  AiMessage copyWith({String? content, bool? fillPost}) {
    return AiMessage(
      role: role,
      content: content ?? this.content,
      createdAt: createdAt,
      fillPost: fillPost ?? this.fillPost,
      task: task,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'r': role,
        'c': content,
        't': createdAt,
        if (fillPost) 'f': true,
        if (task) 'k': true,
      };

  factory AiMessage.fromJson(Map<String, dynamic> j) {
    return AiMessage(
      role: (j['r'] ?? 'assistant').toString() == 'user' ? 'user' : 'assistant',
      content: (j['c'] ?? '').toString(),
      createdAt: (j['t'] is num) ? (j['t'] as num).toInt() : 0,
      fillPost: j['f'] == true,
      task: j['k'] == true,
    );
  }
}

/// 一个对话。
class AiConversation {
  AiConversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.messages,
  });

  final String id;

  String title;

  final int createdAt;

  int updatedAt;

  final List<AiMessage> messages;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'ct': createdAt,
        'ut': updatedAt,
        'm': messages.map((AiMessage m) => m.toJson()).toList(),
      };

  factory AiConversation.fromJson(Map<String, dynamic> j) {
    final Object? raw = j['m'];
    final List<AiMessage> msgs = <AiMessage>[];
    if (raw is List) {
      for (final Object? e in raw) {
        if (e is Map) {
          msgs.add(AiMessage.fromJson(e.cast<String, dynamic>()));
        }
      }
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    return AiConversation(
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? '新对话').toString(),
      createdAt: (j['ct'] is num) ? (j['ct'] as num).toInt() : now,
      updatedAt: (j['ut'] is num) ? (j['ut'] as num).toInt() : now,
      messages: msgs,
    );
  }
}

/// AI 工具箱的全部本地状态：同意标记、连接配置、对话列表。
///
/// ## 为什么放一个 ChangeNotifier
///
/// 页面有三层（入口 → 主界面 → 对话页），每一层都可能改到同一份数据。
/// 用一个 store 统一持有并通知，比在页面之间层层传回调省事得多，
/// 也不会出现「列表页的标题和对话页里的标题不同步」这种问题。
///
/// ## 关于持久化时机
///
/// 对话在**每条消息完成时**落盘一次，而不是每个增量都写 ——
/// 流式输出每秒几十个增量，全写会把 SharedPreferences 写爆。
/// 代价是「生成到一半杀掉 App，最后那半条会丢」，这个取舍是划算的：
/// 反正半条回复对用户也没什么用。
class AiStore extends ChangeNotifier {
  AiStore._(this._prefs);

  final SharedPreferences _prefs;

  /// 免责声明是否已同意。
  static const String kDisclaimerKey = 'fx_ai_disclaimer_v1';

  /// 配置完成后的二次警告是否已看过。
  static const String kWarningKey = 'fx_ai_warning_v1';

  static const String _configKey = 'fx_ai_config_v1';
  static const String _conversationsKey = 'fx_ai_conversations_v1';
  static const String _currentKey = 'fx_ai_current_v1';

  /// 最多保留多少个对话。
  ///
  /// 每个对话的消息数组都整段存在 SharedPreferences 里，
  /// 不设上限的话用久了会把这份 XML 撑得很大（每次读全量解析）。
  static const int maxConversations = 30;

  static Future<AiStore> load() async {
    final AiStore s = AiStore._(await SharedPreferences.getInstance());
    s._restore();
    return s;
  }

  // ---------------------------------------------------------------- 同意标记

  bool get disclaimerAccepted => _prefs.getBool(kDisclaimerKey) ?? false;

  Future<void> acceptDisclaimer() async {
    await _prefs.setBool(kDisclaimerKey, true);
    notifyListeners();
  }

  bool get warningSeen => _prefs.getBool(kWarningKey) ?? false;

  Future<void> markWarningSeen() async {
    await _prefs.setBool(kWarningKey, true);
    notifyListeners();
  }

  // ------------------------------------------------------------------ 配置

  AiConfig? _config;

  /// 已保存的连接配置；没配过为 null。
  AiConfig? get config => _config;

  /// 配置是否齐全到可以发请求。
  bool get configured => _config?.isComplete ?? false;

  Future<void> saveConfig(AiConfig c) async {
    _config = c;
    await _prefs.setString(_configKey, jsonEncode(c.toJson()));
    notifyListeners();
  }

  // ------------------------------------------------------------------ 对话

  final List<AiConversation> _conversations = <AiConversation>[];

  List<AiConversation> get conversations =>
      List<AiConversation>.unmodifiable(_conversations);

  String? _currentId;

  /// 当前对话；没有就返回 null（页面会自己新建）。
  AiConversation? get current {
    if (_currentId == null) return null;
    for (final AiConversation c in _conversations) {
      if (c.id == _currentId) return c;
    }
    return null;
  }

  void _restore() {
    final String? raw = _prefs.getString(_configKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final Object? j = jsonDecode(raw);
        if (j is Map) _config = AiConfig.fromJson(j.cast<String, dynamic>());
      } catch (e, st) {
        // 配置读坏了不能连累对话：丢掉这一项，其余照常恢复。
        debugPrint('AI 配置读取失败：$e');
        debugPrint('$st');
      }
    }

    final String? convRaw = _prefs.getString(_conversationsKey);
    if (convRaw != null && convRaw.isNotEmpty) {
      try {
        final Object? j = jsonDecode(convRaw);
        if (j is List) {
          for (final Object? e in j) {
            if (e is! Map) continue;
            final AiConversation c =
                AiConversation.fromJson(e.cast<String, dynamic>());
            // id 为空的记录是坏数据，丢掉；否则列表里会出现两个「点不动的条目」。
            if (c.id.isEmpty) continue;
            _conversations.add(c);
          }
        }
      } catch (e, st) {
        debugPrint('AI 对话读取失败：$e');
        debugPrint('$st');
      }
    }
    _conversations.sort(
      (AiConversation a, AiConversation b) => b.updatedAt.compareTo(a.updatedAt),
    );

    final String? cur = _prefs.getString(_currentKey);
    if (cur != null && _conversations.any((AiConversation c) => c.id == cur)) {
      _currentId = cur;
    } else if (_conversations.isNotEmpty) {
      _currentId = _conversations.first.id;
    }
  }

  /// 新建一个空对话并设为当前。
  ///
  /// 不立刻落盘：空对话存进去只会占地方，用户一个「新建」点十次就有十个空壳。
  /// 等它有了第一条消息再存。
  AiConversation create({String title = '新对话'}) {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final AiConversation c = AiConversation(
      id: 'c$now-${now.hashCode.toUnsigned(20)}',
      title: title,
      createdAt: now,
      updatedAt: now,
      messages: <AiMessage>[],
    );
    _conversations.insert(0, c);
    _currentId = c.id;
    _trim();
    notifyListeners();
    return c;
  }

  /// 取出当前对话；没有就新建一个。
  AiConversation ensureCurrent() => current ?? create();

  void select(String id) {
    if (_currentId == id) return;
    _currentId = id;
    notifyListeners();
    unawaited(_prefs.setString(_currentKey, id));
  }

  /// 追加一条消息并落盘。
  ///
  /// 返回它在数组里的下标，调用方据此做流式追加。
  Future<int> append(AiMessage message, {String? title}) async {
    final AiConversation c = ensureCurrent();
    c.messages.add(message);
    c.updatedAt = DateTime.now().millisecondsSinceEpoch;
    if (title != null && title.isNotEmpty) c.title = title;
    await _persist();
    return c.messages.length - 1;
  }

  /// 更新某条消息的内容（流式追加用）。
  ///
  /// 只改内存、不写盘、**也不通知** —— 通知交给页面自己的 setState，
  /// 否则每个增量都会让整棵列表重建一次。
  void updateContent(int index, String content) {
    final AiConversation? c = current;
    if (c == null || index < 0 || index >= c.messages.length) return;
    c.messages[index] = c.messages[index].copyWith(content: content);
    c.updatedAt = DateTime.now().millisecondsSinceEpoch;
  }

  /// 把某个对话顶到最前面（发完消息后调用，让列表顺序和「最近用过的在前」一致）。
  Future<void> touch(String id) async {
    final int i = _conversations.indexWhere((AiConversation c) => c.id == id);
    if (i < 0) return;
    final AiConversation c = _conversations.removeAt(i);
    c.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _conversations.insert(0, c);
    await _persist();
  }

  Future<void> rename(String id, String title) async {
    final String clean = title.trim();
    if (clean.isEmpty) return;
    for (final AiConversation c in _conversations) {
      if (c.id == id) {
        c.title = clean;
        break;
      }
    }
    await _persist();
  }

  Future<void> remove(String id) async {
    _conversations.removeWhere((AiConversation c) => c.id == id);
    if (_currentId == id) {
      _currentId = _conversations.isEmpty ? null : _conversations.first.id;
      if (_currentId != null) {
        await _prefs.setString(_currentKey, _currentId!);
      } else {
        await _prefs.remove(_currentKey);
      }
    }
    await _persist();
  }

  /// 清空当前对话的消息（保留对话本身）。
  Future<void> clearCurrent() async {
    final AiConversation? c = current;
    if (c == null) return;
    c.messages.clear();
    c.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _persist();
  }

  void _trim() {
    if (_conversations.length <= maxConversations) return;
    _conversations.removeRange(maxConversations, _conversations.length);
  }

  Future<void> _persist() async {
    _trim();
    final String raw = jsonEncode(
      _conversations.map((AiConversation c) => c.toJson()).toList(),
    );
    await _prefs.setString(_conversationsKey, raw);
    final String? id = _currentId;
    if (id != null) await _prefs.setString(_currentKey, id);
    notifyListeners();
  }

  /// 把一条用户消息的前若干字符当作标题。
  ///
  /// 用户不会去手动改标题，所以自动生成：取第一句的前 18 个字，
  /// 够认出是哪个对话，又不会让列表项变成两行。
  static String titleFrom(String firstUserMessage) {
    final String flat = firstUserMessage
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (flat.isEmpty) return '新对话';
    final List<int> runes = flat.runes.toList();
    if (runes.length <= 18) return flat;
    return '${String.fromCharCodes(runes.take(18))}…';
  }
}

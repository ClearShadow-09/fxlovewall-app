import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../theme/fx_motion.dart';
import '../theme/fx_theme.dart';
import '../ui/widgets/fx_widgets.dart';
import 'ai_client.dart';
import 'ai_config.dart';
import 'ai_prompts.dart';
import 'ai_scrape.dart';
import 'ai_store.dart';

/// AI 助手主界面：多对话 + 流式回答 + 语音输入 + 总结 / 创作两个一次性任务。
///
/// 布局刻意照 DeepSeek 网页版：左边一列历史会话，右边一大块消息流，
/// 输入区固定在底部。桌面端历史列常驻，手机端收进抽屉 ——
/// 同一份数据两种壳，比给手机单独写一套「新建/切换」入口省事，
/// 也不会出现两端对「当前对话」理解不一致的情况。
class AiChatPage extends StatefulWidget {
  const AiChatPage({
    super.key,
    required this.store,
    required this.cookiesProvider,
    required this.onFillPost,
    required this.onOpenConfig,
    this.desktop = false,
  });

  final AiStore store;

  /// 本站 WebView 的 cookie，交给 [AiScraper] 抓帖子用。
  final Future<String> Function() cookiesProvider;

  /// 辅助创作生成的文案交给宿主填进发帖框。
  final void Function(String content) onFillPost;

  /// 请求 hub 打开配置页（配置页的生命周期归 hub 管）。
  final VoidCallback onOpenConfig;

  final bool desktop;

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> {
  final TextEditingController _input = TextEditingController();
  final TextEditingController _fromId = TextEditingController();
  final TextEditingController _toId = TextEditingController();
  final TextEditingController _intent = TextEditingController();

  final ScrollController _scroll = ScrollController();
  final SpeechToText _speech = SpeechToText();

  /// 当前正在生成的那条消息的下标与已收到的分片。
  ///
  /// 分片单独存一份是为了逐段淡入：每个分片是一个独立的 [AnimatedOpacity]，
  /// 新分片进来只淡入它自己，早先的文字保持全不透明。
  /// 如果在每个增量上都重启整条消息的淡入，看起来就是打字机式抖动。
  int? _streamIndex;
  List<String> _streamChunks = <String>[];
  final StringBuffer _buffer = StringBuffer();
  AiStream? _activeStream;
  bool _streaming = false;

  String _error = '';

  // 语音输入。
  bool _speechInit = false;
  bool _speechAvailable = false;
  bool _listening = false;
  String _speechReason = '正在检测语音识别服务…';
  String _lastWords = '';
  String _finalWords = '';

  // 功能面板：null / summarize / compose。
  String? _panel;
  int _summarizeMode = 0;
  DateTime? _fromDate;
  DateTime? _toDate;
  bool _panelBusy = false;
  String _panelStatus = '';

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _initSpeech();
  }

  @override
  void dispose() {
    _activeStream?.stop();
    if (_listening) unawaited(_speech.stop());
    _input.dispose();
    _fromId.dispose();
    _toId.dispose();
    _intent.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------- 语音识别

  Future<void> _initSpeech() async {
    try {
      // 7.5.0 必须先 initialize 再 listen：直接 listen 会抛
      // SpeechToTextNotInitializedException，而且没有任何可读提示。
      final bool ok = await _speech.initialize(
        onStatus: (String status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() => _listening = false);
          }
        },
        onError: (SpeechRecognitionError e) {
          debugPrint('语音识别错误：${e.errorMsg}（永久：${e.permanent}）');
          if (!mounted) return;
          setState(() {
            _listening = false;
            _speechReason = _speechMessage(e.errorMsg, e.permanent);
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _speechInit = ok;
        _speechAvailable = ok;
        if (ok) {
          _speechReason = '按住说话';
        } else {
          _speechReason = '此设备没有可用的语音识别服务';
        }
      });
    } catch (e, st) {
      debugPrint('语音识别初始化失败：$e');
      debugPrint('$st');
      if (mounted) {
        setState(() => _speechReason = '此设备不支持语音识别');
      }
    }
  }

  String _speechMessage(String code, bool permanent) {
    if (permanent) return '语音识别在这台设备上不可用';
    return switch (code) {
      'error_permission' || 'error_service_not_available' =>
        '没有语音识别权限，请到系统设置里允许',
      'error_audio' || 'error_audio_capture' => '麦克风没有读到声音，请检查设备',
      'error_no_speech' => '没有听清，请再试一次',
      'error_network' => '语音服务需要联网，请检查网络',
      _ => '语音识别失败，请再试一次',
    };
  }

  Future<void> _startListening() async {
    if (_listening) return;
    if (!_speechInit || !_speechAvailable) {
      _snack(_speechReason);
      return;
    }
    _lastWords = '';
    _finalWords = '';
    setState(() => _listening = true);
    try {
      final bool started = await _speech.listen(
        onResult: (SpeechRecognitionResult r) {
          _lastWords = r.recognizedWords;
          if (r.finalResult) _finalWords = r.recognizedWords;
        },
      );
      if (!started && mounted) {
        setState(() => _listening = false);
        _snack('麦克风没能启动，请再试一次');
      }
    } catch (e, st) {
      debugPrint('语音识别启动失败：$e');
      debugPrint('$st');
      if (mounted) setState(() => _listening = false);
      _snack('麦克风没能启动，请再试一次');
    }
  }

  Future<void> _stopListening() async {
    if (!_listening) return;
    try {
      await _speech.stop();
    } catch (e, st) {
      debugPrint('停止语音识别失败：$e');
      debugPrint('$st');
    }
    final String words = (_finalWords.isNotEmpty ? _finalWords : _lastWords).trim();
    if (!mounted) return;
    setState(() {
      _listening = false;
      if (words.isNotEmpty) {
        _input.text =
            _input.text.trim().isEmpty ? words : '${_input.text.trim()} $words';
        _input.selection =
            TextSelection.fromPosition(TextPosition(offset: _input.text.length));
      }
    });
  }

  // ------------------------------------------------------------------ 对话

  List<Map<String, String>> _historyForChat() {
    final AiConversation? c = widget.store.current;
    if (c == null) return <Map<String, String>>[];
    return c.messages
        .where((AiMessage m) => !m.task && m.content.trim().isNotEmpty)
        .map((AiMessage m) => <String, String>{'role': m.role, 'content': m.content})
        .toList();
  }

  /// 所有流式任务走同一条链路：落两条消息 → 建流 → 增量写内存 → 完成时落盘。
  ///
  /// [userLabel] 是对话列表里显示的那句话；真正发给模型的是 [user]，
  /// 两者不同 —— 总结真正发出去的是一大段帖子，列表里却只该留「总结 #100–#200」。
  Future<void> _runStream({
    required String system,
    required List<Map<String, String>> history,
    required String user,
    required String userLabel,
    required bool task,
    required bool fillPost,
  }) async {
    final AiConfig? cfg = widget.store.config;
    if (cfg == null || !cfg.isComplete) {
      widget.onOpenConfig();
      return;
    }

    final AiConversation conv = widget.store.ensureCurrent();
    final String convId = conv.id;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final bool fresh = conv.messages.isEmpty;

    await widget.store.append(
      AiMessage(role: 'user', content: userLabel, createdAt: now, task: task),
      title: fresh ? AiStore.titleFrom(userLabel) : null,
    );
    final int index = await widget.store.append(
      AiMessage(
        role: 'assistant',
        content: '',
        createdAt: now + 1,
        task: task,
        fillPost: fillPost,
      ),
    );

    setState(() {
      _streaming = true;
      _streamIndex = index;
      _streamChunks = <String>[];
      _buffer.clear();
      _error = '';
    });
    _scrollToBottom();

    try {
      final AiStream s = AiClient(cfg).stream(
        system: system,
        history: history,
        user: user,
        onDelta: (String delta) {
          if (!mounted) return;
          setState(() {
            _buffer.write(delta);
            _streamChunks.add(delta);
            widget.store.updateContent(index, _buffer.toString());
          });
          _scrollToBottom();
        },
      );
      _activeStream = s;
      await s.done;
      widget.store.updateContent(index, _buffer.toString());
      await widget.store.touch(convId);
      if (mounted) {
        setState(() {
          _streaming = false;
          _activeStream = null;
        });
      }
    } on AiFailure catch (e) {
      final String prefix = _buffer.isEmpty
          ? '生成失败：${e.message}'
          : '${_buffer.toString()}\n\n（生成中断：${e.message}）';
      widget.store.updateContent(index, prefix);
      await widget.store.touch(convId);
      if (mounted) {
        setState(() {
          _streaming = false;
          _activeStream = null;
          _error = e.message;
        });
      }
    } catch (e, st) {
      debugPrint('AI 流式请求异常：$e');
      debugPrint('$st');
      widget.store.updateContent(index, '生成失败，请稍后重试。');
      await widget.store.touch(convId);
      if (mounted) {
        setState(() {
          _streaming = false;
          _activeStream = null;
          _error = '生成失败，请稍后重试。';
        });
      }
    }
  }

  Future<void> _sendChat() async {
    if (_streaming) {
      _snack('正在生成，请等一下或点「停止」。');
      return;
    }
    final String text = _input.text.trim();
    if (text.isEmpty) return;
    final List<Map<String, String>> history = _historyForChat();
    _input.clear();
    await _runStream(
      system: AiPrompts.chat,
      history: history,
      user: AiPrompts.chatUser(text),
      userLabel: text,
      task: false,
      fillPost: false,
    );
  }

  void _stop() {
    _activeStream?.stop();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _snack(String text) {
    if (!mounted || text.isEmpty) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  // -------------------------------------------------------------- 历史会话

  Future<void> _newChat() async {
    if (_streaming) _activeStream?.stop();
    widget.store.create();
    setState(() {
      _error = '';
      _panel = null;
    });
    if (widget.desktop) return;
    _scaffoldKey.currentState?.closeDrawer();
  }

  Future<void> _rename(AiConversation c) async {
    final TextEditingController ctl = TextEditingController(text: c.title);
    final String? next = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('重命名对话'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: '给这个对话起个名字'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(ctl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (next != null && next.trim().isNotEmpty) {
      await widget.store.rename(c.id, next.trim());
      if (mounted) setState(() {});
    }
  }

  Future<void> _delete(AiConversation c) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('删除对话'),
        content: Text('「${c.title}」里的消息会被一并删除，无法恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (_streaming) _activeStream?.stop();
    await widget.store.remove(c.id);
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------------ 总结

  Future<void> _summarize({
    int? fromId,
    int? toId,
    DateTime? fromDate,
    DateTime? toDate,
    required String label,
  }) async {
    setState(() {
      _panelBusy = true;
      _panelStatus = '正在连接站点…';
    });
    try {
      final String cookies = (await widget.cookiesProvider()).trim();
      if (cookies.isEmpty) {
        _snack('请先登录后再总结');
        return;
      }
      final AiScraper scraper =
          AiScraper(cookiesProvider: widget.cookiesProvider);
      final AiScrapeResult result = await scraper.fetch(
        fromId: fromId,
        toId: toId,
        fromDate: fromDate,
        toDate: toDate,
        onProgress: (String message) {
          if (mounted) setState(() => _panelStatus = message);
        },
      );
      if (!mounted) return;
      setState(() => _panel = null);
      final String note = result.capped
          ? '范围内共 ${result.matched} 条，只取最新的 ${result.posts.length} 条。'
          : '共 ${result.matched} 条帖子。';
      _snack(note);
      await _runStream(
        system: AiPrompts.summarize,
        history: const <Map<String, String>>[],
        user: AiPrompts.summarizeUser(result.posts),
        userLabel: label,
        task: true,
        fillPost: false,
      );
    } on FxScrapeException catch (e) {
      debugPrint('抓帖失败：${e.message}');
      if (mounted) {
        setState(() => _panelStatus = e.message);
      }
      _snack(e.message.contains('登录') ? '请先登录后再总结' : e.message);
    } catch (e, st) {
      debugPrint('抓帖异常：$e');
      debugPrint('$st');
      if (mounted) setState(() => _panelStatus = '抓取失败，请稍后再试。');
      _snack('抓取失败，请稍后再试。');
    } finally {
      if (mounted) setState(() => _panelBusy = false);
    }
  }

  void _startSummarize() {
    if (_summarizeMode == 0) {
      final int? from = int.tryParse(_fromId.text.trim());
      final int? to = int.tryParse(_toId.text.trim());
      if (from == null || to == null) {
        _snack('请填写起止帖子编号');
        return;
      }
      if (from > to) {
        _snack('起始编号不能大于结束编号');
        return;
      }
      unawaited(_summarize(
        fromId: from,
        toId: to,
        label: '总结 #$from – #$to',
      ));
      return;
    }
    if (_fromDate == null || _toDate == null) {
      _snack('请选择起止日期');
      return;
    }
    unawaited(_summarize(
      fromDate: _fromDate,
      toDate: _toDate,
      label: '总结 ${_dateText(_fromDate!)} – ${_dateText(_toDate!)}',
    ));
  }

  Future<void> _pickDate({required bool from}) async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: (from ? _fromDate : _toDate) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      helpText: from ? '选择开始日期' : '选择结束日期',
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (from) {
        _fromDate = picked;
      } else {
        _toDate = picked;
      }
    });
  }

  String _dateText(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // ------------------------------------------------------------------ 创作

  void _startCompose() {
    final String intent = _intent.text.trim();
    if (intent.isEmpty) {
      _snack('先写一句你想写什么');
      return;
    }
    setState(() => _panel = null);
    unawaited(_runStream(
      system: AiPrompts.compose,
      history: const <Map<String, String>>[],
      user: AiPrompts.composeUser(intent),
      userLabel: '辅助创作：$intent',
      task: true,
      fillPost: true,
    ));
  }

  // ------------------------------------------------------------------- 构建

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: const Text('AI 助手', style: TextStyle(fontSize: 16)),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: cs.surface,
        leading: widget.desktop
            ? null
            : IconButton(
                icon: const Icon(Icons.menu_rounded),
                tooltip: '历史对话',
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              ),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.tune_rounded),
            tooltip: '重新配置 AI',
            onPressed: widget.onOpenConfig,
          ),
        ],
      ),
      drawer: widget.desktop
          ? null
          : Drawer(
              width: 300,
              child: SafeArea(child: _historyPane(cs)),
            ),
      body: SafeArea(
        child: widget.store.configured
            ? _body(cs)
            : _notConfigured(cs),
      ),
    );
  }

  Widget _notConfigured(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.auto_awesome_outlined, size: 46, color: cs.primary),
            const SizedBox(height: 14),
            Text(
              '尚未配置 AI',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '这个功能用的是你自己的 API Key，先配置好服务商和模型才能开始对话。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: widget.onOpenConfig,
              child: const Text('去配置'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(ColorScheme cs) {
    final Widget main = Column(
      children: <Widget>[
        if (_error.isNotEmpty) _errorBar(cs),
        Expanded(child: _messageList(cs)),
        if (_panel != null) _panelCard(cs),
        _chipRow(cs),
        _composer(cs),
      ],
    );
    if (!widget.desktop) return main;
    return Row(
      children: <Widget>[
        SizedBox(width: 248, child: _historyPane(cs)),
        VerticalDivider(width: 1, color: cs.outlineVariant),
        Expanded(child: main),
      ],
    );
  }

  Widget _errorBar(ColorScheme cs) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      color: cs.error.withValues(alpha: 0.10),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 16, color: cs.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _error,
              style: TextStyle(fontSize: 12.5, color: cs.error),
            ),
          ),
          IconButton(
            onPressed: () => setState(() => _error = ''),
            icon: Icon(Icons.close_rounded, size: 16, color: cs.error),
            tooltip: '关闭',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _messageList(ColorScheme cs) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (BuildContext context, Widget? _) {
        final List<AiMessage> messages = widget.store.current?.messages ??
            const <AiMessage>[];
        if (messages.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.chat_bubble_outline_rounded,
                      size: 40, color: cs.outlineVariant),
                  const SizedBox(height: 12),
                  Text(
                    '说点什么吧',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '可以闲聊，也可以用上面的胶囊总结帖子、辅助创作。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          itemCount: messages.length,
          itemBuilder: (BuildContext context, int i) {
            final AiMessage m = messages[i];
            final bool streaming = _streaming && _streamIndex == i;
            return _MessageBubble(
              message: m,
              chunks: streaming ? _streamChunks : null,
              onFillPost: widget.onFillPost,
            );
          },
        );
      },
    );
  }

  Widget _historyPane(ColorScheme cs) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (BuildContext context, Widget? _) {
        final List<AiConversation> list = widget.store.conversations;
        final String? currentId = widget.store.current?.id;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
              child: Row(
                children: <Widget>[
                  Text(
                    '历史对话',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: _newChat,
                    icon: const Icon(Icons.add_comment_outlined, size: 19),
                    tooltip: '新建对话',
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant),
            Expanded(
              child: list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        '还没有对话，点右上角新建一个。',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                      itemCount: list.length,
                      itemBuilder: (BuildContext context, int i) {
                        final AiConversation c = list[i];
                        final bool active = c.id == currentId;
                        return _HistoryItem(
                          conversation: c,
                          active: active,
                          onTap: () {
                            widget.store.select(c.id);
                            if (!widget.desktop) {
                              _scaffoldKey.currentState?.closeDrawer();
                            }
                            if (mounted) setState(() {});
                          },
                          onRename: () => unawaited(_rename(c)),
                          onDelete: () => unawaited(_delete(c)),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _chipRow(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: <Widget>[
          _chip(
            cs: cs,
            icon: Icons.summarize_outlined,
            label: 'AI 总结',
            active: _panel == 'summarize',
            onTap: () => setState(
                () => _panel = _panel == 'summarize' ? null : 'summarize'),
          ),
          _chip(
            cs: cs,
            icon: Icons.edit_note_outlined,
            label: 'AI 辅助创作',
            active: _panel == 'compose',
            onTap: () =>
                setState(() => _panel = _panel == 'compose' ? null : 'compose'),
          ),
          _chip(
            cs: cs,
            icon: Icons.delete_sweep_outlined,
            label: '清空当前对话',
            active: false,
            onTap: _clearCurrent,
          ),
        ],
      ),
    );
  }

  Widget _chip({
    required ColorScheme cs,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? cs.primary : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 15,
                color: active ? cs.onPrimary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: active ? cs.onPrimary : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _clearCurrent() async {
    if (_streaming) {
      _snack('正在生成，不能清空');
      return;
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('清空当前对话'),
        content: const Text('这条对话里的所有消息都会被删掉，对话本身会保留。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.clearCurrent();
    if (mounted) setState(() {});
  }

  Widget _panelCard(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(fxRadius(context)),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  _panel == 'summarize'
                      ? Icons.summarize_outlined
                      : Icons.edit_note_outlined,
                  size: 17,
                  color: cs.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  _panel == 'summarize' ? 'AI 总结帖子' : 'AI 辅助创作',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => setState(() => _panel = null),
                  icon: Icon(Icons.close_rounded,
                      size: 17, color: cs.onSurfaceVariant),
                  tooltip: '收起',
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 2),
            if (_panel == 'summarize') _summarizePanel(cs),
            if (_panel == 'compose') _composePanel(cs),
          ],
        ),
      ),
    );
  }

  Widget _summarizePanel(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FxSegmented(
          labels: const <String>['按编号', '按日期'],
          selected: _summarizeMode,
          onChanged: (int i) => setState(() => _summarizeMode = i),
        ),
        const SizedBox(height: 10),
        if (_summarizeMode == 0)
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _fromId,
                  enabled: !_panelBusy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '起始编号，如 100',
                    labelText: '起始编号',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _toId,
                  enabled: !_panelBusy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '结束编号，如 200',
                    labelText: '结束编号',
                  ),
                ),
              ),
            ],
          )
        else
          Row(
            children: <Widget>[
              Expanded(
                child: _dateButton(
                  cs: cs,
                  label: '开始日期',
                  value: _fromDate == null ? null : _dateText(_fromDate!),
                  onTap: () => unawaited(_pickDate(from: true)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _dateButton(
                  cs: cs,
                  label: '结束日期',
                  value: _toDate == null ? null : _dateText(_toDate!),
                  onTap: () => unawaited(_pickDate(from: false)),
                ),
              ),
            ],
          ),
        if (_panelStatus.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _panelStatus,
            style: TextStyle(fontSize: 12, height: 1.4, color: cs.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _panelBusy || _streaming ? null : _startSummarize,
            child: Text(_panelBusy ? '抓取中…' : '开始总结'),
          ),
        ),
      ],
    );
  }

  Widget _dateButton({
    required ColorScheme cs,
    required String label,
    required String? value,
    required VoidCallback onTap,
  }) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: cs.outlineVariant),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.calendar_today_outlined, size: 15, color: cs.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              value ?? label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: value == null ? cs.onSurfaceVariant : cs.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _composePanel(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _intent,
          enabled: !_streaming,
          maxLines: 3,
          minLines: 2,
          decoration: const InputDecoration(
            isDense: true,
            hintText: '例如：给暗恋的人写一段表白',
            labelText: '你想写什么',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _streaming ? null : _startCompose,
            child: const Text('生成文案'),
          ),
        ),
      ],
    );
  }

  Widget _composer(ColorScheme cs) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(fxRadius(context)),
              ),
              child: TextField(
                controller: _input,
                maxLines: null,
                minLines: 1,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                enabled: !_streaming,
                style: TextStyle(fontSize: 14.5, color: cs.onSurface),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '给 AI 发消息…',
                  hintStyle:
                      TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
                onSubmitted: (_) => unawaited(_sendChat()),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // 按住说话：不用 tapping 切换，避免和「点一下=发送」抢手势。
          GestureDetector(
            onLongPressStart: (_) => unawaited(_startListening()),
            onLongPressEnd: (_) => unawaited(_stopListening()),
            onLongPressCancel: () => unawaited(_stopListening()),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: _listening
                    ? cs.primary
                    : (_speechAvailable
                        ? cs.surfaceContainerHigh
                        : cs.surfaceContainerHigh.withValues(alpha: 0.5)),
                borderRadius: BorderRadius.circular(fxRadius(context)),
              ),
              alignment: Alignment.center,
              child: Tooltip(
                message: _speechReason,
                child: Icon(
                  _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                  size: 21,
                  color: _listening
                      ? cs.onPrimary
                      : (_speechAvailable ? cs.onSurfaceVariant : cs.outline),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 44,
            height: 44,
            child: _streaming
                ? IconButton.filled(
                    onPressed: _stop,
                    tooltip: '停止生成',
                    icon: const Icon(Icons.stop_rounded, size: 20),
                  )
                : IconButton.filled(
                    onPressed: () => unawaited(_sendChat()),
                    tooltip: '发送',
                    icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 一条消息气泡。streaming 时 [chunks] 非空，每个分片单独淡入。
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.chunks,
    required this.onFillPost,
  });

  final AiMessage message;
  final List<String>? chunks;
  final void Function(String content) onFillPost;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool isUser = message.isUser;
    final TextStyle style = TextStyle(
      fontSize: 14,
      height: 1.55,
      color: isUser ? cs.onPrimary : cs.onSurface,
    );

    final Widget text = chunks == null
        ? SelectableText(message.content, style: style)
        : Wrap(
            spacing: 0,
            runSpacing: 0,
            children: <Widget>[
              for (final String c in chunks!) _FadeChunk(text: c, style: style),
            ],
          );

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: <Widget>[
          if (!isUser) ...<Widget>[
            Container(
              width: 26,
              height: 26,
              margin: const EdgeInsets.only(top: 2, right: 8),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: Icon(Icons.auto_awesome, size: 14, color: cs.primary),
            ),
          ],
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                decoration: BoxDecoration(
                  color: isUser
                      ? cs.primary
                      : cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(fxRadius(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (chunks != null && chunks!.isEmpty)
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(cs.primary),
                        ),
                      )
                    else
                      text,
                    if (message.fillPost &&
                        chunks == null &&
                        message.content.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      FilledButton.tonal(
                        onPressed: () => onFillPost(message.content),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          minimumSize: const Size(0, 34),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(Icons.send_outlined, size: 15),
                            SizedBox(width: 6),
                            Text('一键去发帖', style: TextStyle(fontSize: 12.5)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 每个增量分片单独淡入，已经显示的分片不会跟着重播动画。
class _FadeChunk extends StatefulWidget {
  const _FadeChunk({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_FadeChunk> createState() => _FadeChunkState();
}

class _FadeChunkState extends State<_FadeChunk> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: FxMotion.fast,
      curve: FxMotion.enter,
      child: Text(widget.text, style: widget.style),
    );
  }
}

class _HistoryItem extends StatelessWidget {
  const _HistoryItem({
    required this.conversation,
    required this.active,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final AiConversation conversation;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: active ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(fxRadius(context)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 2, 8),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 16,
                  color: active ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        conversation.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          color: active ? cs.primary : cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${conversation.messages.length} 条消息',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: '更多',
                  padding: EdgeInsets.zero,
                  onSelected: (String value) {
                    if (value == 'rename') onRename();
                    if (value == 'delete') onDelete();
                  },
                  itemBuilder: (BuildContext context) =>
                      const <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(
                      value: 'rename',
                      child: Text('重命名'),
                    ),
                    PopupMenuItem<String>(
                      value: 'delete',
                      child: Text('删除'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

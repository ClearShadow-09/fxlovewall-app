import 'dart:async';

import 'package:flutter/material.dart';

import '../state/fx_settings.dart';
import 'ai_chat_page.dart';
import 'ai_config.dart';
import 'ai_settings_sheet.dart';
import 'ai_store.dart';

/// AI 工具箱的宿主壳：把免责声明 → 配置 → 警告 → 主界面串成一条线。
///
/// 为什么放在一页里做状态机而不是让四个页面互相 push：
/// 这四步其实是「同一件事的四个前提」，用户不该在它们之间反复进栈出栈 ——
/// 比如从主界面回头改配置，改完应该是回到原对话，而不是再压一层新页面。
/// 用一个 [AiHubPage] 持有 [AiStore] 并切换子页，返回关系就变成确定的。
class AiHubPage extends StatefulWidget {
  const AiHubPage({
    super.key,
    required this.settings,
    required this.cookiesProvider,
    required this.onFillPost,
    this.desktop = false,
  });

  /// 宿主传进来的全局设置（主题、强调色、背景图等）。
  final FxSettings settings;

  /// 返回当前 WebView 里本站的 cookie，形如 `a=1; b=2`。
  final Future<String> Function() cookiesProvider;

  /// 把 AI 生成的文案交给宿主，由宿主填进网页发帖框并跳到发帖页。
  final void Function(String content) onFillPost;

  /// 桌面端为 true（Windows 侧栏布局），手机端为 false。
  final bool desktop;

  @override
  State<AiHubPage> createState() => _AiHubPageState();
}

enum _HubStage { loading, disclaimer, config, chat }

class _AiHubPageState extends State<AiHubPage> {
  AiStore? _store;
  _HubStage _stage = _HubStage.loading;

  /// 从主界面进来改配置时为真 —— 保存后回主界面，而不是重新走一遍前提检查。
  bool _reconfiguring = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final AiStore store = await AiStore.load();
      if (!mounted) return;
      setState(() {
        _store = store;
        _stage = _decide(store);
      });
    } catch (e, st) {
      debugPrint('AI 工具箱加载失败：$e');
      debugPrint('$st');
      if (mounted) setState(() => _stage = _HubStage.loading);
    }
  }

  _HubStage _decide(AiStore store) {
    if (!store.disclaimerAccepted) return _HubStage.disclaimer;
    if (!store.configured) return _HubStage.config;
    return _HubStage.chat;
  }

  Future<void> _acceptDisclaimer() async {
    final AiStore? store = _store;
    if (store == null) return;
    await store.acceptDisclaimer();
    if (!mounted) return;
    setState(() => _stage = _decide(store));
  }

  Future<void> _saveConfig(AiConfig cfg, {required bool verified}) async {
    final AiStore? store = _store;
    if (store == null) return;
    await store.saveConfig(cfg);
    if (!mounted) return;
    setState(() {
      _reconfiguring = false;
      _stage = _decide(store);
    });
  }

  void _openConfig() {
    setState(() {
      _reconfiguring = true;
      _stage = _HubStage.config;
    });
  }

  void _backToChat() {
    setState(() {
      _reconfiguring = false;
      _stage = _HubStage.chat;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    switch (_stage) {
      case _HubStage.loading:
        return Scaffold(
          backgroundColor: cs.surface,
          body: const Center(child: CircularProgressIndicator()),
        );

      case _HubStage.disclaimer:
        return AiDisclaimerPage(
          onAccept: _acceptDisclaimer,
          desktop: widget.desktop,
        );

      case _HubStage.config:
        final AiStore? store = _store;
        final AiConfig initial =
            store?.config ??
            const AiConfig(
              presetId: 'custom',
              protocol: AiProtocol.openai,
              baseUrl: '',
              model: '',
              apiKey: '',
            );
        // 从主界面进来时，系统返回键 / AppBar 返回都应该回到原对话，
        // 而不是把整个 AI 工具箱弹出栈。
        return PopScope<Object?>(
          canPop: !_reconfiguring,
          onPopInvokedWithResult: (bool didPop, Object? result) {
            if (!didPop && _reconfiguring) _backToChat();
          },
          child: AiConfigPage(
            initial: initial,
            onSave: _saveConfig,
            desktop: widget.desktop,
            title: _reconfiguring ? '重新配置 AI' : '配置 AI 服务',
            canCancel: _reconfiguring,
          ),
        );

      case _HubStage.chat:
        final AiStore store = _store!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (!store.warningSeen)
              AiWarningBanner(
                onDismiss: () {
                  unawaited(store.markWarningSeen());
                  if (mounted) setState(() {});
                },
              ),
            Expanded(
              child: AiChatPage(
                store: store,
                cookiesProvider: widget.cookiesProvider,
                onFillPost: widget.onFillPost,
                onOpenConfig: _openConfig,
                desktop: widget.desktop,
              ),
            ),
          ],
        );
    }
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/fx_motion.dart';
import '../theme/fx_theme.dart';
import '../ui/widgets/fx_widgets.dart';
import 'ai_client.dart';
import 'ai_config.dart';

/// 免责声明页（首次进入 AI 工具箱时全屏展示）。
///
/// ## 为什么强制倒计时
///
/// 五条要点里每一条都是「用户之后要自己承担后果」的事（花钱、不稳定、
/// Key 的保管）。用户习惯性地直接点掉弹窗，倒计时就是那道让人至少把
/// 文字扫一遍的闸 —— 它不保证读懂，但保证了「没读就点不了」。
class AiDisclaimerPage extends StatefulWidget {
  const AiDisclaimerPage({super.key, required this.onAccept, this.desktop = false});

  final Future<void> Function() onAccept;
  final bool desktop;

  @override
  State<AiDisclaimerPage> createState() => _AiDisclaimerPageState();
}

class _AiDisclaimerPageState extends State<AiDisclaimerPage> {
  static const int _seconds = 5;

  int _left = _seconds;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) return;
      setState(() => _left = _left > 0 ? _left - 1 : 0);
      if (_left <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _accept() async {
    if (_left > 0 || _busy) return;
    setState(() => _busy = true);
    await widget.onAccept();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
              children: <Widget>[
                const FxPageTitle('AI 工具箱 · 内测'),
                const SizedBox(height: 4),
                Text(
                  '继续之前，请先读完下面这几条。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                const _Point(
                  index: 0,
                  icon: Icons.science_outlined,
                  title: '这是 beta / 内测功能',
                  body: '功能可能不稳定，随时可能变更或下线。',
                ),
                const _Point(
                  index: 1,
                  icon: Icons.key_outlined,
                  title: '用的是你自己配置的 AI 服务',
                  body: '软件本身不提供任何 AI 能力，也不经手任何费用。'
                      '你要自己选服务商、自己申请 API Key。',
                ),
                const _Point(
                  index: 2,
                  icon: Icons.account_balance_wallet_outlined,
                  title: '费用全部由你自己承担',
                  body: '调用 AI 产生的全部费用与本软件及站点开发者无关。',
                ),
                const _Point(
                  index: 3,
                  icon: Icons.data_usage_outlined,
                  title: '不保证命中缓存，token 消耗可能较大',
                  body: '每次总结都会把抓到的帖子整段发给服务商，'
                      '请谨慎使用，先用小范围试。',
                ),
                const _Point(
                  index: 4,
                  icon: Icons.lock_outline_rounded,
                  title: 'API Key 只保存在这台设备上',
                  body: '应用不会把它上传到任何第三方服务器。',
                ),
                const SizedBox(height: 22),
                SizedBox(
                  height: 46,
                  child: FilledButton(
                    onPressed: (_left > 0 || _busy) ? null : _accept,
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      disabledBackgroundColor: cs.primary.withValues(alpha: 0.5),
                      disabledForegroundColor: cs.onPrimary.withValues(alpha: 0.8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(fxRadius(context)),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(
                      _left > 0 ? '请阅读 $_left 秒后继续' : '我已知晓并同意',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '不同意的话直接返回即可，这个功能不会出现在任何地方。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({
    required this.index,
    required this.icon,
    required this.title,
    required this.body,
  });

  final int index;
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return FxStaggerIn(
      index: index,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(fxRadius(context)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(icon, size: 19, color: cs.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        body,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 连接配置页。
///
/// 既是首次进入的必经页，也是主界面里「修改配置」打开的页 ——
/// 两处用的是同一套表单，因为它们要维护的字段完全一样。
class AiConfigPage extends StatefulWidget {
  const AiConfigPage({
    super.key,
    required this.initial,
    required this.onSave,
    this.desktop = false,
    this.title = '配置 AI 服务',
    this.canCancel = false,
  });

  /// 已有配置；第一次配置时传一个默认的。
  final AiConfig initial;

  /// 保存回调。[verified] 表示这份配置是否通过了「测试连接」。
  final Future<void> Function(AiConfig config, {required bool verified}) onSave;

  final bool desktop;
  final String title;

  /// 是否显示返回按钮（从主界面进来时显示，首次配置时不显示）。
  final bool canCancel;

  @override
  State<AiConfigPage> createState() => _AiConfigPageState();
}

class _AiConfigPageState extends State<AiConfigPage> {
  late AiProviderPreset _preset = AiPresets.byId(widget.initial.presetId);
  late AiProtocol _protocol = widget.initial.protocol;

  late final TextEditingController _base =
      TextEditingController(text: widget.initial.baseUrl);
  late final TextEditingController _model =
      TextEditingController(text: widget.initial.model);
  late final TextEditingController _key =
      TextEditingController(text: widget.initial.apiKey);

  bool _obscure = true;
  bool _testing = false;
  bool _verified = false;
  bool _saving = false;
  String _error = '';
  int? _latency;

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  AiConfig get _draft => AiConfig(
        presetId: _preset.id,
        protocol: _protocol,
        baseUrl: _base.text.trim(),
        model: _model.text.trim(),
        apiKey: _key.text.trim(),
      );

  /// 换预设：Base URL 和模型一起改。
  ///
  /// 协议跟着预设走 —— 选了 Anthropic 却留着 OpenAI 协议，
  /// 报文结构对不上，测试连接会报一个用户看不懂的 400。
  /// 用户仍然可以再手动切协议（有些自建网关同时支持两种）。
  void _pickPreset(AiProviderPreset p) {
    setState(() {
      _preset = p;
      _protocol = p.protocol;
      _base.text = p.baseUrl;
      _model.text = p.model;
      _verified = false;
      _latency = null;
      _error = '';
    });
  }

  /// 任何手工改动都会让「已验证」作废 —— 验证的是上一份配置。
  void _touch() {
    if (_verified || _error.isNotEmpty) {
      setState(() {
        _verified = false;
        _latency = null;
        _error = '';
      });
    }
  }

  Future<void> _test() async {
    final AiConfig cfg = _draft;
    if (!cfg.isComplete) {
      setState(() => _error = 'Base URL、模型名、API Key 都要填才能测试。');
      return;
    }
    setState(() {
      _testing = true;
      _error = '';
      _verified = false;
      _latency = null;
    });
    final AiPingResult res = await AiClient(cfg).ping();
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (res.ok) {
        _verified = true;
        _latency = res.latencyMs;
      } else {
        _error = res.failure?.message ?? '连接失败。';
      }
    });
  }

  Future<void> _save() async {
    final AiConfig cfg = _draft;
    if (!cfg.isComplete) {
      setState(() => _error = 'Base URL、模型名、API Key 都要填才能保存。');
      return;
    }
    setState(() => _saving = true);
    await widget.onSave(cfg, verified: _verified);
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _openKeyUrl() async {
    final String url = _preset.keyUrl;
    if (url.isEmpty) return;
    // 打不开就静默失败：这一步只是「帮用户少搜一次」，
    // 弹一个「无法打开」反而比什么都不做更烦。
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        automaticallyImplyLeading: widget.canCancel,
        title: Text(widget.title, style: const TextStyle(fontSize: 16)),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: cs.surface,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
            children: <Widget>[
              FxSectionTitle('服务商', accent: cs.primary),
              const FxSubLabel('选一个预设会自动填好 Base URL 和模型，填完还可以改。'),
              _presetGrid(cs),
              if (_preset.hint.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _preset.hint,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
              if (_preset.keyUrl.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _openKeyUrl,
                    icon: const Icon(Icons.open_in_new_rounded, size: 15),
                    label: const Text('去官网申请 API Key'),
                    style: TextButton.styleFrom(
                      foregroundColor: cs.primary,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
              FxSectionTitle('协议', accent: cs.primary),
              const FxSubLabel('绝大多数服务商走 OpenAI 兼容；只有 Anthropic 用原生报文。'),
              FxSegmented(
                labels: const <String>['OpenAI 兼容', 'Anthropic 原生'],
                selected: _protocol == AiProtocol.anthropic ? 1 : 0,
                onChanged: (int i) {
                  setState(() {
                    _protocol =
                        i == 1 ? AiProtocol.anthropic : AiProtocol.openai;
                    _verified = false;
                    _latency = null;
                  });
                },
              ),
              FxSectionTitle('连接信息', accent: cs.primary),
              const FxLabel('Base URL'),
              _field(
                cs: cs,
                controller: _base,
                hint: 'https://api.example.com/v1',
                icon: Icons.link_rounded,
                onChanged: (_) => _touch(),
              ),
              const FxLabel('模型名'),
              _field(
                cs: cs,
                controller: _model,
                hint: 'deepseek-chat',
                icon: Icons.memory_rounded,
                onChanged: (_) => _touch(),
              ),
              const FxLabel('API Key'),
              _field(
                cs: cs,
                controller: _key,
                hint: '只保存在这台设备上',
                icon: Icons.vpn_key_outlined,
                obscure: _obscure,
                onChanged: (_) => _touch(),
                suffix: IconButton(
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 17,
                    color: cs.onSurfaceVariant,
                  ),
                  tooltip: _obscure ? '显示' : '隐藏',
                  splashRadius: 18,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(height: 18),
              _status(cs),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: _testing || _saving ? null : _test,
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: cs.outlineVariant),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(fxRadius(context)),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: _testing
                            ? SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor:
                                      AlwaysStoppedAnimation<Color>(cs.primary),
                                ),
                              )
                            : const Text('测试连接'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: FilledButton(
                        onPressed: _saving ? null : _save,
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.primary,
                          foregroundColor: cs.onPrimary,
                          disabledBackgroundColor:
                              cs.primary.withValues(alpha: 0.5),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(fxRadius(context)),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: _saving
                            ? SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    cs.onPrimary,
                                  ),
                                ),
                              )
                            : const Text('保存并进入'),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (!_verified)
                Text(
                  '尚未验证连接，可能无法使用。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: cs.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _status(ColorScheme cs) {
    return AnimatedSize(
      duration: FxMotion.fast,
      curve: FxMotion.enter,
      alignment: Alignment.topCenter,
      child: _error.isEmpty && !_verified
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    _verified
                        ? Icons.check_circle_outline_rounded
                        : Icons.error_outline_rounded,
                    size: 16,
                    color: _verified ? cs.primary : cs.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _verified
                          ? '连接成功，模型响应耗时 ${_latency ?? 0} 毫秒。'
                          : _error,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: _verified ? cs.primary : cs.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  /// 预设列表。
  ///
  /// 用 Wrap 而不是 ListView：13 个条目在桌面端能排成两三列，
  /// 在手机上自动折成两列，一屏就能看完，不用滚动。
  Widget _presetGrid(ColorScheme cs) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final AiProviderPreset p in AiPresets.all)
          _PresetChip(
            preset: p,
            selected: p.id == _preset.id,
            onTap: () => _pickPreset(p),
          ),
      ],
    );
  }

  Widget _field({
    required ColorScheme cs,
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscure = false,
    ValueChanged<String>? onChanged,
    Widget? suffix,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      onChanged: onChanged,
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
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final AiProviderPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? cs.primary.withValues(alpha: 0.14)
          : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(fxRadius(context)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(fxRadius(context)),
            border: Border.all(
              color: selected ? cs.primary : Colors.transparent,
              width: 1.4,
            ),
          ),
          child: Text(
            preset.name,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? cs.primary : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// 进入主界面后的一次性警告横幅。
///
/// 做成横幅而不是弹窗：弹窗会挡住用户刚想做的事，而这条警告需要的
/// 只是一个「知道了」，横幅 + 手动关闭足够。
class AiWarningBanner extends StatelessWidget {
  const AiWarningBanner({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  static const String text =
      '你正在使用自己配置的 AI，费用由你自行承担；本功能仍在内测，'
      '可能不稳定，且无法保证命中缓存，token 消耗可能较大。';

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(fxRadius(context)),
          border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.info_outline_rounded, size: 17, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: cs.onSurface,
                  ),
                ),
              ),
              IconButton(
                onPressed: onDismiss,
                icon: Icon(Icons.close_rounded,
                    size: 17, color: cs.onSurfaceVariant),
                tooltip: '知道了',
                splashRadius: 16,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

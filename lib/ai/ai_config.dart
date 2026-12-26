/// AI 工具箱的连接配置：服务商预设 + 协议 + 一次请求要用的全部参数。
///
/// ## 为什么把「协议」压到两种
///
/// 上面十几家服务商的接口看着千奇百怪，实际只有两套报文：
///   · `openai`    —— `/chat/completions`，DeepSeek / 千问 / 智谱 / Kimi /
///                    豆包 / OpenAI / Grok / Gemini 的兼容端点 / OpenRouter /
///                    SiliconFlow / MiniMax / 自定义，全都是这一套；
///   · `anthropic` —— 原生 `/v1/messages`，只有 Anthropic 自己用。
/// 协议多一种就多一套解析和一套错误处理，而用户能感知的差异只有
/// 「填哪个地址、填哪个模型」。所以这里只留两种，剩下的一律走 openai。
library;

/// 报文协议。
enum AiProtocol {
  /// OpenAI 兼容的 `/chat/completions`。
  openai,

  /// Anthropic 原生 `/v1/messages`。
  anthropic,
}

extension AiProtocolX on AiProtocol {
  /// 落盘用的稳定标识。改枚举名会丢老配置，所以单独存字符串。
  String get id => this == AiProtocol.anthropic ? 'anthropic' : 'openai';

  /// 界面上给用户看的名字。
  String get label =>
      this == AiProtocol.anthropic ? 'Anthropic 原生' : 'OpenAI 兼容';

  /// 解析落盘值；认不出来的值一律按 openai 处理（兼容性最广的那一种）。
  static AiProtocol parse(String? v) =>
      v == 'anthropic' ? AiProtocol.anthropic : AiProtocol.openai;
}

/// 一个服务商预设。
///
/// 预设只负责「帮用户少抄两行字」：选了之后自动填 Base URL 和默认模型，
/// 填完用户仍然可以改。所以预设里的地址/模型都只是起点，不是白名单。
class AiProviderPreset {
  const AiProviderPreset({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.model,
    required this.protocol,
    this.keyUrl = '',
    this.hint = '',
  });

  /// 稳定标识，落盘用。
  final String id;

  /// 显示名。
  final String name;

  /// 默认 Base URL（不含 `/chat/completions` 这一段）。
  final String baseUrl;

  /// 默认模型名。
  final String model;

  /// 报文协议。
  final AiProtocol protocol;

  /// 申请 Key 的官网地址；空串表示「没有统一入口」。
  final String keyUrl;

  /// 一句话补充，界面上放在预设名下面。
  final String hint;
}

/// 全部预设。
///
/// 默认模型刻意都挑各家**便宜的那一档**：这个功能每次调用都要花钱，
/// 默认给用户一个能跑通的最便宜模型，比默认给最强的更合适。
class AiPresets {
  AiPresets._();

  static const List<AiProviderPreset> all = <AiProviderPreset>[
    AiProviderPreset(
      id: 'deepseek',
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      protocol: AiProtocol.openai,
      keyUrl: 'https://platform.deepseek.com/api_keys',
    ),
    AiProviderPreset(
      id: 'bailian',
      name: '阿里云百炼（千问）',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      model: 'qwen-plus',
      protocol: AiProtocol.openai,
      keyUrl: 'https://bailian.console.aliyun.com/?tab=model#/api-key',
      hint: '走的是百炼的 OpenAI 兼容端点',
    ),
    AiProviderPreset(
      id: 'zhipu',
      name: '智谱 GLM',
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      model: 'glm-4-flash',
      protocol: AiProtocol.openai,
      keyUrl: 'https://open.bigmodel.cn/usercenter/apikeys',
    ),
    AiProviderPreset(
      id: 'kimi',
      name: '月之暗面 Kimi',
      baseUrl: 'https://api.moonshot.cn/v1',
      model: 'moonshot-v1-8k',
      protocol: AiProtocol.openai,
      keyUrl: 'https://platform.moonshot.cn/console/api-keys',
    ),
    AiProviderPreset(
      id: 'doubao',
      name: '字节豆包',
      baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
      model: 'doubao-1-5-pro-32k-250115',
      protocol: AiProtocol.openai,
      keyUrl: 'https://console.volcengine.com/ark/region:ark+cn-beijing/openManagement',
      hint: '模型名要填火山方舟里的推理接入点 ID',
    ),
    AiProviderPreset(
      id: 'openai',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
      protocol: AiProtocol.openai,
      keyUrl: 'https://platform.openai.com/api-keys',
    ),
    AiProviderPreset(
      id: 'anthropic',
      name: 'Anthropic',
      baseUrl: 'https://api.anthropic.com',
      model: 'claude-3-5-haiku-latest',
      protocol: AiProtocol.anthropic,
      keyUrl: 'https://console.anthropic.com/settings/keys',
      hint: '只有这一家走 Anthropic 原生报文',
    ),
    AiProviderPreset(
      id: 'grok',
      name: 'Grok（xAI）',
      baseUrl: 'https://api.x.ai/v1',
      model: 'grok-2-latest',
      protocol: AiProtocol.openai,
      keyUrl: 'https://console.x.ai/',
    ),
    AiProviderPreset(
      id: 'gemini',
      name: 'Google Gemini',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      model: 'gemini-2.0-flash',
      protocol: AiProtocol.openai,
      keyUrl: 'https://aistudio.google.com/apikey',
      hint: '走 Gemini 的 OpenAI 兼容端点',
    ),
    AiProviderPreset(
      id: 'openrouter',
      name: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      model: 'openai/gpt-4o-mini',
      protocol: AiProtocol.openai,
      keyUrl: 'https://openrouter.ai/keys',
      hint: '模型名要带厂商前缀，例如 openai/gpt-4o-mini',
    ),
    AiProviderPreset(
      id: 'siliconflow',
      name: '硅基流动 SiliconFlow',
      baseUrl: 'https://api.siliconflow.cn/v1',
      model: 'Qwen/Qwen2.5-7B-Instruct',
      protocol: AiProtocol.openai,
      keyUrl: 'https://cloud.siliconflow.cn/account/ak',
    ),
    AiProviderPreset(
      id: 'minimax',
      name: 'MiniMax',
      baseUrl: 'https://api.minimaxi.com/v1',
      model: 'MiniMax-Text-01',
      protocol: AiProtocol.openai,
      keyUrl: 'https://platform.minimaxi.com/user-center/basic-information/interface-key',
    ),
    AiProviderPreset(
      id: 'custom',
      name: '自定义 OpenAI 兼容',
      baseUrl: '',
      model: '',
      protocol: AiProtocol.openai,
      hint: '自己填 Base URL 和模型名',
    ),
  ];

  /// 按 id 取预设；认不出来的 id 落到「自定义」上，避免老配置读不回来。
  static AiProviderPreset byId(String id) {
    for (final AiProviderPreset p in all) {
      if (p.id == id) return p;
    }
    return all.last;
  }
}

/// 一次请求要用的全部连接参数。
class AiConfig {
  const AiConfig({
    required this.presetId,
    required this.protocol,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
  });

  /// 选中的预设 id（只用来在界面上高亮，不参与请求）。
  final String presetId;

  final AiProtocol protocol;

  /// Base URL，用户可以随手改。
  final String baseUrl;

  final String model;

  final String apiKey;

  /// 三项都齐了才允许发请求。缺一项就发，只会把服务端的报错原样丢给用户。
  bool get isComplete =>
      baseUrl.trim().isNotEmpty &&
      model.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty;

  /// 真正要 POST 的地址。
  ///
  /// 用户的 Base URL 五花八门：有的带尾斜杠、有的已经写到 `/v1`、
  /// 有的干脆把完整路径都填了。这里把这几种写法都收敛成同一个结果，
  /// 否则「地址填错」会变成一个很难自查的坑。
  String get chatEndpoint {
    String base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (protocol == AiProtocol.anthropic) {
      return base.endsWith('/v1') ? '$base/messages' : '$base/v1/messages';
    }
    return base.endsWith('/chat/completions') ? base : '$base/chat/completions';
  }

  AiConfig copyWith({
    String? presetId,
    AiProtocol? protocol,
    String? baseUrl,
    String? model,
    String? apiKey,
  }) {
    return AiConfig(
      presetId: presetId ?? this.presetId,
      protocol: protocol ?? this.protocol,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      apiKey: apiKey ?? this.apiKey,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'presetId': presetId,
        'protocol': protocol.id,
        'baseUrl': baseUrl,
        'model': model,
        'apiKey': apiKey,
      };

  factory AiConfig.fromJson(Map<String, dynamic> j) {
    return AiConfig(
      presetId: (j['presetId'] ?? 'custom').toString(),
      protocol: AiProtocolX.parse(j['protocol']?.toString()),
      baseUrl: (j['baseUrl'] ?? '').toString(),
      model: (j['model'] ?? '').toString(),
      apiKey: (j['apiKey'] ?? '').toString(),
    );
  }
}

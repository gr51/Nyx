// 提供不含凭据的常见模型供应商连接快捷预设目录。
import 'model_protocol.dart';

final class ProviderPreset {
  const ProviderPreset({
    required this.name,
    required this.protocol,
    required this.baseUrl,
    required this.modelIds,
  });

  final String name;
  final ModelProtocol protocol;
  final String baseUrl;
  final List<String> modelIds;
}

abstract final class ProviderPresets {
  static const all = <ProviderPreset>[
    ProviderPreset(
      name: 'OpenAI',
      protocol: ModelProtocol.openAiChat,
      baseUrl: 'https://api.openai.com/v1',
      modelIds: ['gpt-4.1', 'gpt-4.1-mini'],
    ),
    ProviderPreset(
      name: 'Anthropic Claude',
      protocol: ModelProtocol.anthropicMessages,
      baseUrl: 'https://api.anthropic.com',
      modelIds: ['claude-sonnet-4-5', 'claude-haiku-4-5'],
    ),
    ProviderPreset(
      name: 'Google Gemini',
      protocol: ModelProtocol.geminiGenerateContent,
      baseUrl: 'https://generativelanguage.googleapis.com',
      modelIds: ['gemini-2.5-pro', 'gemini-2.5-flash'],
    ),
    ProviderPreset(
      name: 'DeepSeek',
      protocol: ModelProtocol.openAiChat,
      baseUrl: 'https://api.deepseek.com/v1',
      modelIds: ['deepseek-chat', 'deepseek-reasoner'],
    ),
    ProviderPreset(
      name: 'OpenRouter',
      protocol: ModelProtocol.openAiChat,
      baseUrl: 'https://openrouter.ai/api/v1',
      modelIds: ['openai/gpt-4.1', 'anthropic/claude-sonnet-4.5'],
    ),
    ProviderPreset(
      name: 'xAI Grok',
      protocol: ModelProtocol.openAiChat,
      baseUrl: 'https://api.x.ai/v1',
      modelIds: ['grok-3', 'grok-3-mini'],
    ),
    ProviderPreset(
      name: 'Zhipu',
      protocol: ModelProtocol.openAiChat,
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      modelIds: ['glm-4.5', 'glm-4.5-air'],
    ),
    ProviderPreset(
      name: 'MiniMax',
      protocol: ModelProtocol.openAiChat,
      baseUrl: 'https://api.minimax.io/v1',
      modelIds: ['MiniMax-M1', 'MiniMax-Text-01'],
    ),
    ProviderPreset(
      name: 'Ollama',
      protocol: ModelProtocol.openAiChat,
      baseUrl: 'http://127.0.0.1:11434/v1',
      modelIds: ['qwen3', 'llama3.3'],
    ),
    ProviderPreset(
      name: 'Custom',
      protocol: ModelProtocol.openAiChat,
      baseUrl: '',
      modelIds: [],
    ),
  ];
}

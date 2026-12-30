// 定义图像生成后端协议枚举及其默认端点、默认模型与能力矩阵。
enum ImageGenerationProtocol {
  openAiImages(
    id: 'openai-images',
    label: 'OpenAI 兼容（Images）',
    description: '标准 /v1/images/generations 与 /v1/images/edits，适配 GPT-Image、OneAPI/NewAPI、硅基流动等',
    defaultBaseUrl: 'https://api.openai.com/v1',
    defaultModelId: 'gpt-image-1',
    supportsReferenceImages: true,
    maxReferenceImages: 4,
    supportsNegativePrompt: false,
    supportsCustomWorkflow: false,
    requiresApiKey: true,
  ),
  openAiChatImage(
    id: 'openai-chat-image',
    label: 'OpenAI 兼容（对话生图）',
    description: '通过 /v1/chat/completions 多模态发图与解析图链/Base64，适配中转 Nano Banana / GPT-4o-image / Gemini-image',
    defaultBaseUrl: 'https://api.openai.com/v1',
    defaultModelId: 'gemini-2.5-flash-image-preview',
    supportsReferenceImages: true,
    maxReferenceImages: 4,
    supportsNegativePrompt: false,
    supportsCustomWorkflow: false,
    requiresApiKey: true,
  ),
  geminiNative(
    id: 'gemini-native',
    label: 'Gemini 原生图像',
    description: 'Google Gemini 原生 generateContent 多参考图生图（Nano Banana / gemini-*-image）',
    defaultBaseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    defaultModelId: 'gemini-2.5-flash-image-preview',
    supportsReferenceImages: true,
    maxReferenceImages: 4,
    supportsNegativePrompt: false,
    supportsCustomWorkflow: false,
    requiresApiKey: true,
  ),
  volcengineSeedream(
    id: 'volcengine-seedream',
    label: '火山方舟 / Seedream',
    description: '豆包 Seedream 图像接口，支持多参考图数组保持角色一致',
    defaultBaseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
    defaultModelId: 'doubao-seedream-3-0-t2i-250415',
    supportsReferenceImages: true,
    maxReferenceImages: 4,
    supportsNegativePrompt: false,
    supportsCustomWorkflow: false,
    requiresApiKey: true,
  ),
  novelAi(
    id: 'novelai',
    label: 'NovelAI',
    description: 'NovelAI v3 / v4 / v4.5 图像接口，支持正负面词与角色参考图',
    defaultBaseUrl: 'https://image.novelai.net',
    defaultModelId: 'nai-diffusion-4-full',
    supportsReferenceImages: true,
    maxReferenceImages: 2,
    supportsNegativePrompt: true,
    supportsCustomWorkflow: false,
    requiresApiKey: true,
  ),
  comfyUi(
    id: 'comfyui',
    label: 'ComfyUI 工作流',
    description: '本地或云端 ComfyUI，支持导入 API JSON 并通过 {{prompt}} / {{ref_image_1}} 占位符注入',
    defaultBaseUrl: 'http://127.0.0.1:8188',
    defaultModelId: '',
    supportsReferenceImages: true,
    maxReferenceImages: 4,
    supportsNegativePrompt: true,
    supportsCustomWorkflow: true,
    requiresApiKey: false,
  ),
  sdWebUi(
    id: 'sd-webui',
    label: 'SD WebUI（A1111 / Forge）',
    description: '本地或远程 Stable Diffusion WebUI 的 txt2img / img2img 接口',
    defaultBaseUrl: 'http://127.0.0.1:7860',
    defaultModelId: '',
    supportsReferenceImages: true,
    maxReferenceImages: 1,
    supportsNegativePrompt: true,
    supportsCustomWorkflow: false,
    requiresApiKey: false,
  );

  const ImageGenerationProtocol({
    required this.id,
    required this.label,
    required this.description,
    required this.defaultBaseUrl,
    required this.defaultModelId,
    required this.supportsReferenceImages,
    required this.maxReferenceImages,
    required this.supportsNegativePrompt,
    required this.supportsCustomWorkflow,
    required this.requiresApiKey,
  });

  final String id;
  final String label;
  final String description;
  final String defaultBaseUrl;
  final String defaultModelId;
  final bool supportsReferenceImages;
  final int maxReferenceImages;
  final bool supportsNegativePrompt;
  final bool supportsCustomWorkflow;
  final bool requiresApiKey;

  static ImageGenerationProtocol fromId(String? value) {
    for (final item in values) {
      if (item.id == value) return item;
    }
    return openAiImages;
  }
}

/// 常用画面比例预设，映射到像素尺寸与接口比例参数。
enum ImageAspectRatio {
  portrait34('3:4', '竖图 3:4（立绘）', 896, 1152, '1024x1536'),
  portrait916('9:16', '长竖图 9:16（手机全屏）', 768, 1344, '1024x1536'),
  square11('1:1', '方图 1:1（头像/定妆）', 1024, 1024, '1024x1024'),
  landscape43('4:3', '横图 4:3（插画）', 1152, 896, '1536x1024'),
  landscape169('16:9', '宽屏 16:9（场景 CG）', 1344, 768, '1536x1024');

  const ImageAspectRatio(
    this.id,
    this.label,
    this.width,
    this.height,
    this.openAiSize,
  );

  final String id;
  final String label;
  final int width;
  final int height;
  final String openAiSize;

  static ImageAspectRatio fromId(String? value) {
    for (final item in values) {
      if (item.id == value) return item;
    }
    return landscape43;
  }
}

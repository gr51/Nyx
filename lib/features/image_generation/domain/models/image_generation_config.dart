// 定义图像生成配置档案与全局配置集合，支持多后端并存与一键切换。
import 'image_generation_protocol.dart';

final class ImageGenerationProfile {
  const ImageGenerationProfile({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    this.apiKey = '',
    this.modelId = '',
    this.defaultAspectRatio = ImageAspectRatio.landscape43,
    this.defaultStylePrompt = '',
    this.defaultNegativePrompt =
        'lowres, bad anatomy, bad hands, text, error, missing fingers, blurry, watermark',
    this.customWorkflowJson = '',
    this.workflowName = '',
    this.timeoutSeconds = 120,
    this.maxRetries = 0,
  });

  final String id;
  final String name;
  final ImageGenerationProtocol protocol;
  final String baseUrl;
  final String apiKey;
  final String modelId;
  final ImageAspectRatio defaultAspectRatio;
  final String defaultStylePrompt;
  final String defaultNegativePrompt;
  final String customWorkflowJson;
  final String workflowName;
  final int timeoutSeconds;
  final int maxRetries;

  bool get isReady {
    if (baseUrl.trim().isEmpty) return false;
    if (protocol.requiresApiKey && apiKey.trim().isEmpty) return false;
    if (protocol.supportsCustomWorkflow &&
        customWorkflowJson.trim().isEmpty &&
        workflowName.trim().isEmpty) {
      return false;
    }
    return true;
  }

  ImageGenerationProfile copyWith({
    String? id,
    String? name,
    ImageGenerationProtocol? protocol,
    String? baseUrl,
    String? apiKey,
    String? modelId,
    ImageAspectRatio? defaultAspectRatio,
    String? defaultStylePrompt,
    String? defaultNegativePrompt,
    String? customWorkflowJson,
    String? workflowName,
    int? timeoutSeconds,
    int? maxRetries,
  }) => ImageGenerationProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    protocol: protocol ?? this.protocol,
    baseUrl: baseUrl ?? this.baseUrl,
    apiKey: apiKey ?? this.apiKey,
    modelId: modelId ?? this.modelId,
    defaultAspectRatio: defaultAspectRatio ?? this.defaultAspectRatio,
    defaultStylePrompt: defaultStylePrompt ?? this.defaultStylePrompt,
    defaultNegativePrompt: defaultNegativePrompt ?? this.defaultNegativePrompt,
    customWorkflowJson: customWorkflowJson ?? this.customWorkflowJson,
    workflowName: workflowName ?? this.workflowName,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    maxRetries: maxRetries ?? this.maxRetries,
  );

  Map<String, Object?> toJson({bool includeSecret = true}) => {
    'id': id,
    'name': name,
    'protocol': protocol.id,
    'baseUrl': baseUrl,
    if (includeSecret) 'apiKey': apiKey,
    'modelId': modelId,
    'defaultAspectRatio': defaultAspectRatio.id,
    'defaultStylePrompt': defaultStylePrompt,
    'defaultNegativePrompt': defaultNegativePrompt,
    'workflowName': workflowName,
    'customWorkflowJson': customWorkflowJson,
    'timeoutSeconds': timeoutSeconds,
    'maxRetries': maxRetries,
  };

  factory ImageGenerationProfile.fromJson(
    Map<String, Object?> json, {
    String? secretApiKey,
  }) {
    final protocol = ImageGenerationProtocol.fromId(json['protocol'] as String?);
    return ImageGenerationProfile(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? json['id'] as String
          : 'img-profile-default',
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? json['name'] as String
          : protocol.label,
      protocol: protocol,
      baseUrl: (json['baseUrl'] as String?) ?? protocol.defaultBaseUrl,
      apiKey: secretApiKey ?? (json['apiKey'] as String?) ?? '',
      modelId: (json['modelId'] as String?) ?? protocol.defaultModelId,
      defaultAspectRatio: ImageAspectRatio.fromId(
        json['defaultAspectRatio'] as String?,
      ),
      defaultStylePrompt: (json['defaultStylePrompt'] as String?) ?? '',
      defaultNegativePrompt:
          (json['defaultNegativePrompt'] as String?) ??
          'lowres, bad anatomy, bad hands, text, error, missing fingers, blurry, watermark',
      customWorkflowJson: (json['customWorkflowJson'] as String?) ?? '',
      timeoutSeconds: (json['timeoutSeconds'] as int?)?.clamp(15, 600) ?? 120,
      workflowName: (json['workflowName'] as String?) ?? '',
      maxRetries: (json['maxRetries'] as int?)?.clamp(0, 5) ?? 0,
    );
  }
}

final class ImageGenerationConfiguration {
  const ImageGenerationConfiguration({
    this.profiles = const [],
    this.activeProfileId,
  });

  final List<ImageGenerationProfile> profiles;
  final String? activeProfileId;

  ImageGenerationProfile? get activeProfile {
    if (profiles.isEmpty) return null;
    if (activeProfileId != null) {
      for (final p in profiles) {
        if (p.id == activeProfileId) return p;
      }
    }
    return profiles.first;
  }

  ImageGenerationConfiguration copyWith({
    List<ImageGenerationProfile>? profiles,
    String? activeProfileId,
    bool clearActive = false,
  }) => ImageGenerationConfiguration(
    profiles: profiles ?? this.profiles,
    activeProfileId: clearActive
        ? null
        : (activeProfileId ?? this.activeProfileId),
  );
}

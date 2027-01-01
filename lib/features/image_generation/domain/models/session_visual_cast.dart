// 定义会话级视觉演员表、绑定参考图与生成画廊，不修改聊天会话文档版本。
/// 视觉资产分层类型：区分人物身份、服装、场景与最终成品图。
enum VisualAssetKind {
  identity('identity', '人物身份'),
  outfit('outfit', '服装设定'),
  scene('scene', '场景环境'),
  finalImage('final_image', '成品图');

  const VisualAssetKind(this.id, this.label);
  final String id;
  final String label;

  static VisualAssetKind fromId(String? value) {
    for (final item in values) {
      if (item.id == value) return item;
    }
    return finalImage;
  }
}

/// 生图候选生命周期状态。
enum ImageCandidateStatus {
  ready('ready', '待采用'),
  adopted('adopted', '已采用'),
  discarded('discarded', '已放弃');

  const ImageCandidateStatus(this.id, this.label);
  final String id;
  final String label;

  static ImageCandidateStatus fromId(String? value) {
    for (final item in values) {
      if (item.id == value) return item;
    }
    return ready;
  }
}

/// 单次生图产出的候选记录：固定 seed、参考图 SHA-256 hash、最终 prompt 与模型标识。
final class ImageGenerationCandidate {
  const ImageGenerationCandidate({
    required this.id,
    required this.kind,
    required this.imagePath,
    required this.prompt,
    required this.finalPrompt,
    required this.modelId,
    required this.seed,
    required this.createdAt,
    this.referenceHashes = const [],
    this.status = ImageCandidateStatus.ready,
    this.aspectRatioId = '3:4',
    this.messageKey,
    this.castMemberIds = const [],
    this.castMemberNames = const [],
    this.targetMemberId,
    this.adoptedAt,
  });

  final String id;
  final VisualAssetKind kind;
  final String imagePath;
  final String prompt;
  final String finalPrompt;
  final String modelId;
  final int seed;
  final List<String> referenceHashes;
  final ImageCandidateStatus status;
  final String aspectRatioId;
  final String? messageKey;
  final List<String> castMemberIds;
  final List<String> castMemberNames;
  final String? targetMemberId;
  final DateTime createdAt;
  final DateTime? adoptedAt;

  ImageGenerationCandidate copyWith({
    ImageCandidateStatus? status,
    DateTime? adoptedAt,
  }) => ImageGenerationCandidate(
    id: id,
    kind: kind,
    imagePath: imagePath,
    prompt: prompt,
    finalPrompt: finalPrompt,
    modelId: modelId,
    seed: seed,
    referenceHashes: referenceHashes,
    status: status ?? this.status,
    aspectRatioId: aspectRatioId,
    messageKey: messageKey,
    castMemberIds: castMemberIds,
    castMemberNames: castMemberNames,
    targetMemberId: targetMemberId,
    createdAt: createdAt,
    adoptedAt: adoptedAt ?? this.adoptedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.id,
    'imagePath': imagePath,
    'prompt': prompt,
    'finalPrompt': finalPrompt,
    'modelId': modelId,
    'seed': seed,
    if (referenceHashes.isNotEmpty) 'referenceHashes': referenceHashes,
    'status': status.id,
    'aspectRatioId': aspectRatioId,
    if (messageKey != null) 'messageKey': messageKey,
    if (castMemberIds.isNotEmpty) 'castMemberIds': castMemberIds,
    if (castMemberNames.isNotEmpty) 'castMemberNames': castMemberNames,
    if (targetMemberId != null) 'targetMemberId': targetMemberId,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (adoptedAt != null) 'adoptedAt': adoptedAt!.toUtc().toIso8601String(),
  };

  factory ImageGenerationCandidate.fromJson(Map<String, Object?> json) =>
      ImageGenerationCandidate(
        id: (json['id'] as String?) ?? '',
        kind: VisualAssetKind.fromId(json['kind'] as String?),
        imagePath: (json['imagePath'] as String?) ?? '',
        prompt: (json['prompt'] as String?) ?? '',
        finalPrompt: (json['finalPrompt'] as String?) ?? '',
        modelId: (json['modelId'] as String?) ?? '',
        seed: (json['seed'] as num?)?.toInt() ?? 0,
        referenceHashes: [
          for (final item in (json['referenceHashes'] as List? ?? const []))
            if (item is String && item.isNotEmpty) item,
        ],
        status: ImageCandidateStatus.fromId(json['status'] as String?),
        aspectRatioId: (json['aspectRatioId'] as String?) ?? '3:4',
        messageKey: json['messageKey'] as String?,
        castMemberIds: [
          for (final item in (json['castMemberIds'] as List? ?? const []))
            if (item is String) item,
        ],
        castMemberNames: [
          for (final item in (json['castMemberNames'] as List? ?? const []))
            if (item is String) item,
        ],
        targetMemberId: json['targetMemberId'] as String?,
        createdAt:
            DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        adoptedAt: DateTime.tryParse((json['adoptedAt'] as String?) ?? ''),
      );
}

enum VisualCastRole {
  protagonist('protagonist', '主角（我）'),
  character('character', '主角色'),
  npc('npc', '出场角色 / NPC');

  const VisualCastRole(this.id, this.label);
  final String id;
  final String label;

  static VisualCastRole fromId(String? value) {
    for (final item in values) {
      if (item.id == value) return item;
    }
    return npc;
  }
}

/// 本会话内绑定固定形象的单个角色条目。
final class VisualCastMember {
  const VisualCastMember({
    required this.id,
    required this.name,
    this.aliases = const [],
    this.role = VisualCastRole.npc,
    this.appearancePrompt = '',
    this.referenceImagePaths = const [],
    this.sourceTag,
  });

  final String id;
  final String name;
  final List<String> aliases;
  final VisualCastRole role;

  /// 固定外貌特征描述（发色、发型、瞳色、服饰、气质）。
  final String appearancePrompt;

  /// 已锁定的参考图相对路径（最多 2 张，第一张为主定妆照）。
  final List<String> referenceImagePaths;

  /// 可选来源标记（如 'persona' / 'card-main' / 'extracted'）。
  final String? sourceTag;

  bool get hasReferenceImage => referenceImagePaths.isNotEmpty;

  bool matchesName(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    if (name.trim().toLowerCase() == normalized) return true;
    for (final alias in aliases) {
      if (alias.trim().toLowerCase() == normalized) return true;
    }
    return false;
  }

  VisualCastMember copyWith({
    String? id,
    String? name,
    List<String>? aliases,
    VisualCastRole? role,
    String? appearancePrompt,
    List<String>? referenceImagePaths,
    String? sourceTag,
  }) => VisualCastMember(
    id: id ?? this.id,
    name: name ?? this.name,
    aliases: aliases ?? this.aliases,
    role: role ?? this.role,
    appearancePrompt: appearancePrompt ?? this.appearancePrompt,
    referenceImagePaths: referenceImagePaths ?? this.referenceImagePaths,
    sourceTag: sourceTag ?? this.sourceTag,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'aliases': aliases,
    'role': role.id,
    'appearancePrompt': appearancePrompt,
    'referenceImagePaths': referenceImagePaths,
    if (sourceTag != null) 'sourceTag': sourceTag,
  };

  factory VisualCastMember.fromJson(Map<String, Object?> json) =>
      VisualCastMember(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        aliases: [
          for (final item in (json['aliases'] as List? ?? const []))
            if (item is String && item.trim().isNotEmpty) item.trim(),
        ],
        role: VisualCastRole.fromId(json['role'] as String?),
        appearancePrompt: (json['appearancePrompt'] as String?) ?? '',
        referenceImagePaths: [
          for (final item in (json['referenceImagePaths'] as List? ?? const []))
            if (item is String && item.trim().isNotEmpty) item.trim(),
        ],
        sourceTag: json['sourceTag'] as String?,
      );
}

/// 单张生成结果记录，可归属某条消息也可独立存在画廊中。
final class SessionGeneratedImage {
  const SessionGeneratedImage({
    required this.id,
    required this.imagePath,
    required this.prompt,
    required this.createdAt,
    this.messageKey,
    this.aspectRatioId = '3:4',
    this.castMemberIds = const [],
    this.castMemberNames = const [],
    this.isPortraitSheet = false,
    this.assetKind = VisualAssetKind.finalImage,
    this.seed,
    this.modelId,
    this.finalPrompt,
    this.referenceHashes = const [],
    this.candidateId,
  });

  final String id;
  final String imagePath;
  final String prompt;
  final DateTime createdAt;

  /// 关联的消息标识（turnId / recordId），为空表示自由生成或定妆照。
  final String? messageKey;
  final String aspectRatioId;
  final List<String> castMemberIds;
  final List<String> castMemberNames;
  final bool isPortraitSheet;
  final VisualAssetKind assetKind;
  final int? seed;
  final String? modelId;
  final String? finalPrompt;
  final List<String> referenceHashes;
  final String? candidateId;

  Map<String, Object?> toJson() => {
    'id': id,
    'imagePath': imagePath,
    'prompt': prompt,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (messageKey != null) 'messageKey': messageKey,
    'aspectRatioId': aspectRatioId,
    'castMemberIds': castMemberIds,
    'castMemberNames': castMemberNames,
    if (isPortraitSheet) 'isPortraitSheet': true,
    if (assetKind != VisualAssetKind.finalImage) 'assetKind': assetKind.id,
    if (seed != null) 'seed': seed,
    if (modelId != null && modelId!.isNotEmpty) 'modelId': modelId,
    if (finalPrompt != null && finalPrompt!.isNotEmpty)
      'finalPrompt': finalPrompt,
    if (referenceHashes.isNotEmpty) 'referenceHashes': referenceHashes,
    if (candidateId != null) 'candidateId': candidateId,
  };

  factory SessionGeneratedImage.fromJson(Map<String, Object?> json) =>
      SessionGeneratedImage(
        id: (json['id'] as String?) ?? '',
        imagePath: (json['imagePath'] as String?) ?? '',
        prompt: (json['prompt'] as String?) ?? '',
        createdAt:
            DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        messageKey: json['messageKey'] as String?,
        aspectRatioId: (json['aspectRatioId'] as String?) ?? '3:4',
        castMemberIds: [
          for (final item in (json['castMemberIds'] as List? ?? const []))
            if (item is String) item,
        ],
        castMemberNames: [
          for (final item in (json['castMemberNames'] as List? ?? const []))
            if (item is String) item,
        ],
        isPortraitSheet: json['isPortraitSheet'] == true,
        assetKind: VisualAssetKind.fromId(json['assetKind'] as String?),
        seed: (json['seed'] as num?)?.toInt(),
        modelId: json['modelId'] as String?,
        finalPrompt: json['finalPrompt'] as String?,
        referenceHashes: [
          for (final item in (json['referenceHashes'] as List? ?? const []))
            if (item is String && item.isNotEmpty) item,
        ],
        candidateId: json['candidateId'] as String?,
      );
}

/// 会话级视觉状态：画风、多角色演员表、生成画廊、用户手动指定的舞台图。
final class SessionVisualState {
  const SessionVisualState({
    required this.sessionId,
    this.stylePrompt = '',
    this.negativePrompt = '',
    this.defaultAspectRatioId = '4:3',
    this.autoGenerateImages = false,
    this.members = const [],
    this.gallery = const [],
    this.candidates = const [],
    this.stageBackgroundPath,
    this.stageSpritePath,
    this.scenePromptDrafts = const {},
  });

  final String sessionId;
  final String stylePrompt;
  final String negativePrompt;
  final String defaultAspectRatioId;
  final bool autoGenerateImages;
  final List<VisualCastMember> members;
  final List<SessionGeneratedImage> gallery;
  final List<ImageGenerationCandidate> candidates;

  List<ImageGenerationCandidate> get readyCandidates => [
    for (final item in candidates)
      if (item.status == ImageCandidateStatus.ready) item,
  ];

  /// 用户显式设为当前视觉小说舞台的背景/立绘（优先级高于脚本覆盖与表情立绘）。
  final String? stageBackgroundPath;
  final String? stageSpritePath;

  /// 按 messageKey（或 '__default__'）持久化最近一次 AI 提炼/编辑的画面提示词，重新打开弹窗不丢失。
  final Map<String, String> scenePromptDrafts;

  List<SessionGeneratedImage> imagesForMessage(String? messageKey) {
    if (messageKey == null || messageKey.isEmpty) return const [];
    return [
      for (final item in gallery)
        if (item.messageKey == messageKey) item,
    ];
  }

  VisualCastMember? memberById(String id) {
    for (final m in members) {
      if (m.id == id) return m;
    }
    return null;
  }

  SessionVisualState copyWith({
    String? stylePrompt,
    String? negativePrompt,
    String? defaultAspectRatioId,
    bool? autoGenerateImages,
    List<VisualCastMember>? members,
    List<SessionGeneratedImage>? gallery,
    List<ImageGenerationCandidate>? candidates,
    String? stageBackgroundPath,
    bool clearStageBackground = false,
    String? stageSpritePath,
    bool clearStageSprite = false,
    Map<String, String>? scenePromptDrafts,
  }) => SessionVisualState(
    sessionId: sessionId,
    stylePrompt: stylePrompt ?? this.stylePrompt,
    negativePrompt: negativePrompt ?? this.negativePrompt,
    defaultAspectRatioId: defaultAspectRatioId ?? this.defaultAspectRatioId,
    autoGenerateImages: autoGenerateImages ?? this.autoGenerateImages,
    members: members ?? this.members,
    gallery: gallery ?? this.gallery,
    candidates: candidates ?? this.candidates,
    stageBackgroundPath: clearStageBackground
        ? null
        : (stageBackgroundPath ?? this.stageBackgroundPath),
    stageSpritePath: clearStageSprite
        ? null
        : (stageSpritePath ?? this.stageSpritePath),
    scenePromptDrafts: scenePromptDrafts ?? this.scenePromptDrafts,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'sessionId': sessionId,
    'stylePrompt': stylePrompt,
    'negativePrompt': negativePrompt,
    'defaultAspectRatioId': defaultAspectRatioId,
    if (autoGenerateImages) 'autoGenerateImages': true,
    'members': [for (final m in members) m.toJson()],
    'gallery': [for (final g in gallery) g.toJson()],
    if (candidates.isNotEmpty)
      'candidates': [for (final c in candidates) c.toJson()],
    if (stageBackgroundPath != null) 'stageBackgroundPath': stageBackgroundPath,
    if (stageSpritePath != null) 'stageSpritePath': stageSpritePath,
    if (scenePromptDrafts.isNotEmpty) 'scenePromptDrafts': scenePromptDrafts,
  };

  factory SessionVisualState.fromJson(
    String sessionId,
    Map<String, Object?> json,
  ) {
    final rawDrafts = json['scenePromptDrafts'];
    final drafts = <String, String>{};
    if (rawDrafts is Map) {
      for (final entry in rawDrafts.entries) {
        if (entry.key is String && entry.value is String) {
          drafts[entry.key as String] = entry.value as String;
        }
      }
    }
    return SessionVisualState(
      sessionId: sessionId,
      stylePrompt: (json['stylePrompt'] as String?) ?? '',
      negativePrompt: (json['negativePrompt'] as String?) ?? '',
      defaultAspectRatioId: (json['defaultAspectRatioId'] as String?) ?? '4:3',
      autoGenerateImages: (json['autoGenerateImages'] as bool?) ?? false,
      members: [
        for (final item in (json['members'] as List? ?? const []))
          if (item is Map)
            VisualCastMember.fromJson(item.cast<String, Object?>()),
      ],
      gallery: [
        for (final item in (json['gallery'] as List? ?? const []))
          if (item is Map)
            SessionGeneratedImage.fromJson(item.cast<String, Object?>()),
      ],
      candidates: [
        for (final item in (json['candidates'] as List? ?? const []))
          if (item is Map)
            ImageGenerationCandidate.fromJson(item.cast<String, Object?>()),
      ],
      stageBackgroundPath: json['stageBackgroundPath'] as String?,
      stageSpritePath: json['stageSpritePath'] as String?,
      scenePromptDrafts: drafts,
    );
  }
}

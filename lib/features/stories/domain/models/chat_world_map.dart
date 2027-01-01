// 描述会话级互动地图与人物关系图谱：地点节点、路径连接、人物节点、关系连线与同步偏好。
enum ChatWorldMapSyncMode {
  /// 手动点击同步按钮后才调用模型更新图谱。
  manual,

  /// 每轮故事回复完成后在后台静默同步更新图谱。
  silent,
}

enum ChatRelationSentiment {
  friendly,
  neutral,
  tense,
  hostile,
  romantic,
}

final class ChatMapLocation {
  const ChatMapLocation({
    required this.id,
    required this.name,
    this.summary = '',
    this.isCurrent = false,
    this.tags = const [],
  });

  static const maxIdChars = 48;
  static const maxNameChars = 48;
  static const maxSummaryChars = 180;
  static const maxTags = 4;
  static const maxTagChars = 20;

  final String id;
  final String name;
  final String summary;
  final bool isCurrent;
  final List<String> tags;

  bool get isValid =>
      id.trim().isNotEmpty &&
      id.length <= maxIdChars &&
      name.trim().isNotEmpty &&
      name.length <= maxNameChars &&
      summary.length <= maxSummaryChars &&
      tags.length <= maxTags &&
      tags.every((tag) => tag.trim().isNotEmpty && tag.length <= maxTagChars);

  ChatMapLocation copyWith({
    String? id,
    String? name,
    String? summary,
    bool? isCurrent,
    List<String>? tags,
  }) => ChatMapLocation(
    id: id ?? this.id,
    name: name ?? this.name,
    summary: summary ?? this.summary,
    isCurrent: isCurrent ?? this.isCurrent,
    tags: List<String>.unmodifiable(tags ?? this.tags),
  );

  @override
  bool operator ==(Object other) {
    if (other is! ChatMapLocation) return false;
    if (other.id != id ||
        other.name != name ||
        other.summary != summary ||
        other.isCurrent != isCurrent ||
        other.tags.length != tags.length) {
      return false;
    }
    for (var index = 0; index < tags.length; index++) {
      if (other.tags[index] != tags[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(id, name, summary, isCurrent, Object.hashAll(tags));
}

final class ChatMapRoute {
  const ChatMapRoute({
    required this.fromId,
    required this.toId,
    this.label = '',
  });

  static const maxLabelChars = 32;

  final String fromId;
  final String toId;
  final String label;

  bool get isValid =>
      fromId.trim().isNotEmpty &&
      fromId.length <= ChatMapLocation.maxIdChars &&
      toId.trim().isNotEmpty &&
      toId.length <= ChatMapLocation.maxIdChars &&
      fromId != toId &&
      label.length <= maxLabelChars;

  @override
  bool operator ==(Object other) =>
      other is ChatMapRoute &&
      other.fromId == fromId &&
      other.toId == toId &&
      other.label == label;

  @override
  int get hashCode => Object.hash(fromId, toId, label);
}

final class ChatMapCharacter {
  const ChatMapCharacter({
    required this.id,
    required this.name,
    this.role = '',
    this.locationId,
    this.attitude = '',
    this.summary = '',
    this.isPlayer = false,
  });

  static const maxIdChars = 48;
  static const maxNameChars = 48;
  static const maxRoleChars = 36;
  static const maxAttitudeChars = 32;
  static const maxSummaryChars = 180;

  final String id;
  final String name;
  final String role;
  final String? locationId;
  final String attitude;
  final String summary;
  final bool isPlayer;

  bool get isValid =>
      id.trim().isNotEmpty &&
      id.length <= maxIdChars &&
      name.trim().isNotEmpty &&
      name.length <= maxNameChars &&
      role.length <= maxRoleChars &&
      (locationId == null ||
          (locationId!.trim().isNotEmpty &&
              locationId!.length <= ChatMapLocation.maxIdChars)) &&
      attitude.length <= maxAttitudeChars &&
      summary.length <= maxSummaryChars;

  @override
  bool operator ==(Object other) =>
      other is ChatMapCharacter &&
      other.id == id &&
      other.name == name &&
      other.role == role &&
      other.locationId == locationId &&
      other.attitude == attitude &&
      other.summary == summary &&
      other.isPlayer == isPlayer;

  @override
  int get hashCode =>
      Object.hash(id, name, role, locationId, attitude, summary, isPlayer);
}

final class ChatMapRelation {
  const ChatMapRelation({
    required this.fromId,
    required this.toId,
    required this.label,
    this.sentiment = ChatRelationSentiment.neutral,
  });

  static const maxLabelChars = 36;

  final String fromId;
  final String toId;
  final String label;
  final ChatRelationSentiment sentiment;

  bool get isValid =>
      fromId.trim().isNotEmpty &&
      fromId.length <= ChatMapCharacter.maxIdChars &&
      toId.trim().isNotEmpty &&
      toId.length <= ChatMapCharacter.maxIdChars &&
      fromId != toId &&
      label.trim().isNotEmpty &&
      label.length <= maxLabelChars;

  @override
  bool operator ==(Object other) =>
      other is ChatMapRelation &&
      other.fromId == fromId &&
      other.toId == toId &&
      other.label == label &&
      other.sentiment == sentiment;

  @override
  int get hashCode => Object.hash(fromId, toId, label, sentiment);
}

final class ChatWorldMap {
  const ChatWorldMap({
    this.syncMode = ChatWorldMapSyncMode.manual,
    this.syncedTurnId,
    this.syncedReplyIndex = 0,
    this.syncedAtIso,
    this.syncedBranchKey,
    this.syncedOperationScope,
    this.sceneNote = '',
    this.locations = const [],
    this.routes = const [],
    this.characters = const [],
    this.relations = const [],
  });

  const ChatWorldMap.empty({
    this.syncMode = ChatWorldMapSyncMode.manual,
  }) : syncedTurnId = null,
       syncedReplyIndex = 0,
       syncedAtIso = null,
       syncedBranchKey = null,
       syncedOperationScope = null,
       sceneNote = '',
       locations = const [],
       routes = const [],
       characters = const [],
       relations = const [];

  static const maxSceneNoteChars = 200;
  static const maxLocations = 16;
  static const maxRoutes = 32;
  static const maxCharacters = 16;
  static const maxRelations = 32;

  final ChatWorldMapSyncMode syncMode;
  final String? syncedTurnId;
  final int syncedReplyIndex;
  final String? syncedAtIso;
  final String? syncedBranchKey;
  final String? syncedOperationScope;
  final String sceneNote;
  final List<ChatMapLocation> locations;
  final List<ChatMapRoute> routes;
  final List<ChatMapCharacter> characters;
  final List<ChatMapRelation> relations;

  bool get hasData =>
      locations.isNotEmpty ||
      characters.isNotEmpty ||
      sceneNote.trim().isNotEmpty;

  bool get isDefault =>
      syncMode == ChatWorldMapSyncMode.manual &&
      syncedTurnId == null &&
      syncedAtIso == null &&
      syncedBranchKey == null &&
      syncedOperationScope == null &&
      !hasData;

  bool matchesTurn({required String turnId, required int replyIndex}) =>
      syncedTurnId == turnId && syncedReplyIndex == replyIndex;

  bool get isValid =>
      syncedReplyIndex >= 0 &&
      (syncedTurnId == null || syncedTurnId!.trim().isNotEmpty) &&
      (syncedAtIso == null || syncedAtIso!.trim().isNotEmpty) &&
      (syncedBranchKey == null ||
          (syncedTurnId != null && syncedBranchKey!.length == 64)) &&
      (syncedOperationScope == null ||
          (syncedBranchKey != null &&
              syncedOperationScope!.isNotEmpty &&
              syncedOperationScope!.length <= 80)) &&
      sceneNote.length <= maxSceneNoteChars &&
      locations.length <= maxLocations &&
      locations.every((item) => item.isValid) &&
      routes.length <= maxRoutes &&
      routes.every((item) => item.isValid) &&
      characters.length <= maxCharacters &&
      characters.every((item) => item.isValid) &&
      relations.length <= maxRelations &&
      relations.every((item) => item.isValid);

  ChatWorldMap copyWith({
    ChatWorldMapSyncMode? syncMode,
    String? syncedTurnId,
    bool clearSyncMarker = false,
    int? syncedReplyIndex,
    String? syncedAtIso,
    String? syncedBranchKey,
    String? syncedOperationScope,
    String? sceneNote,
    List<ChatMapLocation>? locations,
    List<ChatMapRoute>? routes,
    List<ChatMapCharacter>? characters,
    List<ChatMapRelation>? relations,
  }) => ChatWorldMap(
    syncMode: syncMode ?? this.syncMode,
    syncedTurnId: clearSyncMarker ? null : (syncedTurnId ?? this.syncedTurnId),
    syncedReplyIndex: clearSyncMarker
        ? 0
        : (syncedReplyIndex ?? this.syncedReplyIndex),
    syncedAtIso: clearSyncMarker ? null : (syncedAtIso ?? this.syncedAtIso),
    syncedBranchKey: clearSyncMarker
        ? null
        : (syncedBranchKey ?? this.syncedBranchKey),
    syncedOperationScope: clearSyncMarker
        ? null
        : (syncedOperationScope ?? this.syncedOperationScope),
    sceneNote: sceneNote ?? this.sceneNote,
    locations: List<ChatMapLocation>.unmodifiable(locations ?? this.locations),
    routes: List<ChatMapRoute>.unmodifiable(routes ?? this.routes),
    characters: List<ChatMapCharacter>.unmodifiable(
      characters ?? this.characters,
    ),
    relations: List<ChatMapRelation>.unmodifiable(relations ?? this.relations),
  );

  @override
  bool operator ==(Object other) {
    if (other is! ChatWorldMap) return false;
    if (other.syncMode != syncMode ||
        other.syncedTurnId != syncedTurnId ||
        other.syncedReplyIndex != syncedReplyIndex ||
        other.syncedAtIso != syncedAtIso ||
        other.syncedBranchKey != syncedBranchKey ||
        other.syncedOperationScope != syncedOperationScope ||
        other.sceneNote != sceneNote ||
        other.locations.length != locations.length ||
        other.routes.length != routes.length ||
        other.characters.length != characters.length ||
        other.relations.length != relations.length) {
      return false;
    }
    for (var i = 0; i < locations.length; i++) {
      if (other.locations[i] != locations[i]) return false;
    }
    for (var i = 0; i < routes.length; i++) {
      if (other.routes[i] != routes[i]) return false;
    }
    for (var i = 0; i < characters.length; i++) {
      if (other.characters[i] != characters[i]) return false;
    }
    for (var i = 0; i < relations.length; i++) {
      if (other.relations[i] != relations[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    syncMode,
    syncedTurnId,
    syncedReplyIndex,
    syncedAtIso,
    syncedBranchKey,
    syncedOperationScope,
    sceneNote,
    Object.hashAll(locations),
    Object.hashAll(routes),
    Object.hashAll(characters),
    Object.hashAll(relations),
  );
}

// 编解码会话级地图与人物关系图谱快照；默认空状态时省略字段以兼容既有存档。
import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_world_map.dart';

abstract final class ChatWorldMapMapper {
  static const key = 'worldMap';
  static const _requiredKeys = {
    'syncMode',
    'syncedTurnId',
    'syncedReplyIndex',
    'syncedAtIso',
    'sceneNote',
    'locations',
    'routes',
    'characters',
    'relations',
  };
  static const _allowedKeys = {
    ..._requiredKeys,
    'syncSource',
    'syncedBranchKey',
    'syncedOperationScope',
  };
  static const _locationKeys = {'id', 'name', 'summary', 'isCurrent', 'tags'};
  static const _routeKeys = {'fromId', 'toId', 'label'};
  static const _characterKeys = {
    'id',
    'name',
    'role',
    'locationId',
    'attitude',
    'summary',
    'isPlayer',
  };
  static const _relationKeys = {'fromId', 'toId', 'label', 'sentiment'};

  static Map<String, Object?>? encode(ChatWorldMap value) {
    if (!value.isValid) _invalid();
    if (value.isDefault) return null;
    return {
      'syncMode': value.syncMode.name,
      'syncedTurnId': value.syncedTurnId,
      'syncedReplyIndex': value.syncedReplyIndex,
      'syncedAtIso': value.syncedAtIso,
      'syncedBranchKey': ?value.syncedBranchKey,
      'syncedOperationScope': ?value.syncedOperationScope,
      'sceneNote': value.sceneNote,
      'locations': [
        for (final loc in value.locations)
          {
            'id': loc.id,
            'name': loc.name,
            'summary': loc.summary,
            'isCurrent': loc.isCurrent,
            'tags': loc.tags,
          },
      ],
      'routes': [
        for (final route in value.routes)
          {
            'fromId': route.fromId,
            'toId': route.toId,
            'label': route.label,
          },
      ],
      'characters': [
        for (final character in value.characters)
          {
            'id': character.id,
            'name': character.name,
            'role': character.role,
            'locationId': character.locationId,
            'attitude': character.attitude,
            'summary': character.summary,
            'isPlayer': character.isPlayer,
          },
      ],
      'relations': [
        for (final rel in value.relations)
          {
            'fromId': rel.fromId,
            'toId': rel.toId,
            'label': rel.label,
            'sentiment': rel.sentiment.name,
          },
      ],
    };
  }

  static ChatWorldMap read(Object? value) {
    if (value is! Map<String, Object?> ||
        !_requiredKeys.every(value.containsKey) ||
        !value.keys.every(_allowedKeys.contains)) {
      _invalid();
    }
    final syncMode = _readSyncMode(value['syncMode']);
    final syncedTurnId = value['syncedTurnId'];
    final syncedReplyIndex = value['syncedReplyIndex'];
    final syncedAtIso = value['syncedAtIso'];
    final syncedBranchKey = value['syncedBranchKey'];
    final syncedOperationScope = value['syncedOperationScope'];
    final sceneNote = value['sceneNote'];
    final rawLocations = value['locations'];
    final rawRoutes = value['routes'];
    final rawCharacters = value['characters'];
    final rawRelations = value['relations'];
    if ((syncedTurnId != null && syncedTurnId is! String) ||
        syncedReplyIndex is! int ||
        (syncedAtIso != null && syncedAtIso is! String) ||
        (syncedBranchKey != null && syncedBranchKey is! String) ||
        (syncedOperationScope != null && syncedOperationScope is! String) ||
        sceneNote is! String ||
        rawLocations is! List<Object?> ||
        rawRoutes is! List<Object?> ||
        rawCharacters is! List<Object?> ||
        rawRelations is! List<Object?>) {
      _invalid();
    }

    final locations = <ChatMapLocation>[];
    for (final item in rawLocations) {
      if (item is! Map<String, Object?> ||
          item.length != _locationKeys.length ||
          !_locationKeys.every(item.containsKey)) {
        _invalid();
      }
      final id = item['id'];
      final name = item['name'];
      final summary = item['summary'];
      final isCurrent = item['isCurrent'];
      final rawTags = item['tags'];
      if (id is! String ||
          name is! String ||
          summary is! String ||
          isCurrent is! bool ||
          rawTags is! List<Object?>) {
        _invalid();
      }
      final tags = <String>[];
      for (final tag in rawTags) {
        if (tag is! String) _invalid();
        tags.add(tag);
      }
      locations.add(
        ChatMapLocation(
          id: id,
          name: name,
          summary: summary,
          isCurrent: isCurrent,
          tags: List<String>.unmodifiable(tags),
        ),
      );
    }

    final routes = <ChatMapRoute>[];
    for (final item in rawRoutes) {
      if (item is! Map<String, Object?> ||
          item.length != _routeKeys.length ||
          !_routeKeys.every(item.containsKey)) {
        _invalid();
      }
      final fromId = item['fromId'];
      final toId = item['toId'];
      final label = item['label'];
      if (fromId is! String || toId is! String || label is! String) {
        _invalid();
      }
      routes.add(ChatMapRoute(fromId: fromId, toId: toId, label: label));
    }

    final characters = <ChatMapCharacter>[];
    for (final item in rawCharacters) {
      if (item is! Map<String, Object?> ||
          item.length != _characterKeys.length ||
          !_characterKeys.every(item.containsKey)) {
        _invalid();
      }
      final id = item['id'];
      final name = item['name'];
      final role = item['role'];
      final locationId = item['locationId'];
      final attitude = item['attitude'];
      final summary = item['summary'];
      final isPlayer = item['isPlayer'];
      if (id is! String ||
          name is! String ||
          role is! String ||
          (locationId != null && locationId is! String) ||
          attitude is! String ||
          summary is! String ||
          isPlayer is! bool) {
        _invalid();
      }
      characters.add(
        ChatMapCharacter(
          id: id,
          name: name,
          role: role,
          locationId: locationId as String?,
          attitude: attitude,
          summary: summary,
          isPlayer: isPlayer,
        ),
      );
    }

    final relations = <ChatMapRelation>[];
    for (final item in rawRelations) {
      if (item is! Map<String, Object?> ||
          item.length != _relationKeys.length ||
          !_relationKeys.every(item.containsKey)) {
        _invalid();
      }
      final fromId = item['fromId'];
      final toId = item['toId'];
      final label = item['label'];
      final sentiment = _readSentiment(item['sentiment']);
      if (fromId is! String || toId is! String || label is! String) {
        _invalid();
      }
      relations.add(
        ChatMapRelation(
          fromId: fromId,
          toId: toId,
          label: label,
          sentiment: sentiment,
        ),
      );
    }

    final result = ChatWorldMap(
      syncMode: syncMode,
      syncedTurnId: syncedTurnId as String?,
      syncedReplyIndex: syncedReplyIndex,
      syncedAtIso: syncedAtIso as String?,
      syncedBranchKey: syncedBranchKey as String?,
      syncedOperationScope: syncedOperationScope as String?,
      sceneNote: sceneNote,
      locations: List<ChatMapLocation>.unmodifiable(locations),
      routes: List<ChatMapRoute>.unmodifiable(routes),
      characters: List<ChatMapCharacter>.unmodifiable(characters),
      relations: List<ChatMapRelation>.unmodifiable(relations),
    );
    if (!result.isValid || result.isDefault) _invalid();
    return result;
  }

  static ChatWorldMapSyncMode _readSyncMode(Object? value) {
    if (value is! String) _invalid();
    for (final item in ChatWorldMapSyncMode.values) {
      if (item.name == value) return item;
    }
    _invalid();
  }

  static ChatRelationSentiment _readSentiment(Object? value) {
    if (value is! String) _invalid();
    for (final item in ChatRelationSentiment.values) {
      if (item.name == value) return item;
    }
    _invalid();
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}

// 提供向量记忆测试的合成来源、会话与无网络 embedding 和记忆仓库替身。
import 'dart:typed_data';

import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_chunk.dart';
import 'package:nyx/features/memory/domain/repositories/memory_embedder.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';

const vectorCharacter = CharacterCard(
  id: 'vector-character',
  name: '合成角色',
  description: '测试角色',
  openingMessage: '合成开场白',
  tags: [],
);

ChatSession vectorSession([String id = 'vector-session']) =>
    ChatSession(vectorCharacter, id: id, now: DateTime.utc(2026));

MemoryChunk vectorChunk(
  String id,
  String text, {
  MemorySourceKind kind = MemorySourceKind.message,
  int order = 0,
}) => MemoryChunk(
  id: id,
  text: text,
  hash: 'hash-$text',
  source: MemorySource(
    id: 'source-$id',
    kind: kind,
    text: text,
    speaker: '角色',
    order: order,
  ),
);

MemoryVectorRecord vectorRecord(
  String id, {
  String model = 'fake/model-a',
  List<double> vector = const [1, 0],
  String text = '合成旧记录',
}) => MemoryVectorRecord(
  chunk: vectorChunk(id, text),
  model: model,
  vector: Float32List.fromList(vector),
);

final class FakeMemoryEmbedder implements MemoryEmbedder {
  FakeMemoryEmbedder({this.model = 'fake/model-a'});

  @override
  String model;
  List<double> vector = [1, 0];
  Object? failure;
  Future<void>? barrier;
  final calls = <List<String>>[];

  @override
  Future<List<List<double>>> embed(List<String> texts) async {
    calls.add(List.of(texts));
    if (barrier case final wait?) await wait;
    if (failure case final error?) throw error;
    return [for (final _ in texts) List.of(vector)];
  }
}

final class FakeVectorMemoryRepository implements SessionMemoryRepository {
  MemorySettings settings = const MemorySettings();
  MemoryInjectionSettings? injection;
  final entries = <String, List<MemoryEntry>>{};

  @override
  Future<MemorySettings> loadSettings() async => settings;
  @override
  Future<void> saveSettings(MemorySettings value) async => settings = value;
  @override
  Future<List<MemoryEntry>> loadEntries(String sessionId) async =>
      entries[sessionId] ?? const [];
  @override
  Future<void> saveEntries(String sessionId, List<MemoryEntry> value) async {
    entries[sessionId] = List.of(value);
  }

  @override
  Future<SessionMemory> loadSessionMemory(String sessionId) async =>
      (entries: await loadEntries(sessionId), injectionSettings: injection);
  @override
  Future<void> saveSessionInjectionSettings(
    String sessionId,
    MemoryInjectionSettings? settings,
  ) async => injection = settings;
}

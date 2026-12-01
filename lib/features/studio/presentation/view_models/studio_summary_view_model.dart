// 读取工坊各入口的当前值（模型、人设、默认预设与资源数量），供工坊行尾显示。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

/// 工坊行尾值；为空表示尚未读取或读取失败，行尾不显示。
typedef StudioSummary = ({
  bool? modelConfigured,
  String? modelLabel,
  String? personaLabel,
  String? presetLabel,
  int? worldbookCount,
  int? regexCount,
  int? quickPhraseCount,
});

class StudioSummaryViewModel extends ChangeNotifier {
  StudioSummaryViewModel({this.models, this.personas, this.resources}) {
    _changes = resources?.changes.listen((_) => unawaited(_loadResources()));
  }

  final ModelConnectionRepository? models;
  final PersonaRepository? personas;
  final ResourceCatalogRepository? resources;
  StreamSubscription<void>? _changes;
  bool _disposed = false;

  StudioSummary _value = (
    modelConfigured: null,
    modelLabel: null,
    personaLabel: null,
    presetLabel: null,
    worldbookCount: null,
    regexCount: null,
    quickPhraseCount: null,
  );
  StudioSummary get value => _value;

  /// 每次回到工坊时调用，以显示二级页面里的最新修改。
  Future<void> load() =>
      Future.wait([_loadModels(), _loadPersonas(), _loadResources()]);

  Future<void> _loadModels() async {
    final repository = models;
    if (repository == null) return;
    try {
      final config = await repository.loadConfiguration();
      _publish((
        modelConfigured: config.providers.any((p) => p.modelIds.isNotEmpty),
        modelLabel: config.label(config.currentTarget),
        personaLabel: _value.personaLabel,
        presetLabel: _value.presetLabel,
        worldbookCount: _value.worldbookCount,
        regexCount: _value.regexCount,
        quickPhraseCount: _value.quickPhraseCount,
      ));
    } catch (_) {
      // 读取失败时不显示当前值，进入模型页后由该页给出原因。
    }
  }

  Future<void> _loadPersonas() async {
    final repository = personas;
    if (repository == null) return;
    try {
      final library = await repository.load();
      _publish((
        modelConfigured: _value.modelConfigured,
        modelLabel: _value.modelLabel,
        personaLabel: library.defaultPersona?.name,
        presetLabel: _value.presetLabel,
        worldbookCount: _value.worldbookCount,
        regexCount: _value.regexCount,
        quickPhraseCount: _value.quickPhraseCount,
      ));
    } catch (_) {}
  }

  Future<void> _loadResources() async {
    final repository = resources;
    if (repository == null) return;
    try {
      final catalog = await repository.load();
      String? preset;
      for (final item in catalog.presets) {
        if (item.id == catalog.defaultPresetId) preset = item.name;
      }
      _publish((
        modelConfigured: _value.modelConfigured,
        modelLabel: _value.modelLabel,
        personaLabel: _value.personaLabel,
        presetLabel: preset,
        worldbookCount: catalog.worldbooks.length,
        regexCount: catalog.regexRules.length,
        quickPhraseCount: catalog.quickPhrases.length,
      ));
    } catch (_) {}
  }

  void _publish(StudioSummary next) {
    if (_disposed || next == _value) return;
    _value = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_changes?.cancel());
    super.dispose();
  }
}

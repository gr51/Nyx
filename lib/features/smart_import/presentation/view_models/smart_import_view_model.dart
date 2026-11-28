// 管理单文件智能导入的选择、预览和原子保存，隔离取消、重复确认及迟到异步结果。
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/data/services/preset_companion_adopter.dart';
import 'package:nyx/features/chat_resources/domain/models/character_resource_adoption.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/models/character_import_limits.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

import '../../domain/models/smart_import_preview.dart';
import 'smart_import_failure_message.dart';

enum SmartImportPhase { idle, reading, ready, saving, done }

typedef InspectSmartImport = Future<SmartImportPreview> Function(
  LocalFile file,
);
typedef PrepareSmartImport = Future<SmartImportPreview> Function(
  SmartImportPreview preview,
  ResourceCatalogSnapshot current,
);
typedef AdoptSmartImportCharacter = Future<CharacterResourceAdoption> Function(
  CharacterImportDraft draft,
);

final class SmartImportViewModel extends ChangeNotifier {
  SmartImportViewModel({
    required this.pickFile,
    required this.inspect,
    required this.prepareResources,
    required this.characters,
    required this.catalog,
    required this.adoptCharacter,
  });

  final PickLocalFile pickFile;
  final InspectSmartImport inspect;
  final PrepareSmartImport prepareResources;
  final CharacterRepository characters;
  final ResourceCatalogRepository catalog;
  final AdoptSmartImportCharacter adoptCharacter;

  SmartImportPhase _phase = SmartImportPhase.idle;
  SmartImportPreview? _preview;
  SmartImportResult? _result;
  String? _error;
  bool _disposed = false;
  int _operation = 0;
  bool _saving = false;

  SmartImportPhase get phase => _phase;
  SmartImportPreview? get preview => _preview;
  SmartImportResult? get result => _result;
  String? get error => _error;
  bool get busy => _saving || _phase == SmartImportPhase.reading;

  bool _current(int operation) => !_disposed && operation == _operation;

  /// 取消或读取失败时保留上一次预览；忙碌或销毁后不操作。
  Future<void> pick() async {
    if (_disposed || busy) {
      return;
    }
    final operation = ++_operation;
    final previousPhase = _phase;
    _phase = SmartImportPhase.reading;
    _error = null;
    notifyListeners();
    String? fileName;
    try {
      if (!_current(operation)) {
        return;
      }
      final file = await pickFile(
        extensions: const ['png', 'json', 'jsonl', 'charx', 'zip'],
        maxBytes: maxCardFileBytes,
      );
      if (!_current(operation)) {
        return;
      }
      if (file == null) {
        _phase = previousPhase;
        return;
      }
      fileName = file.name;
      var next = await inspect(file);
      if (!_current(operation)) {
        return;
      }
      if (next.resources.isNotEmpty || next.bundle != null) {
        final current = await catalog.load();
        if (!_current(operation)) {
          return;
        }
        next = await prepareResources(next, current);
        if (!_current(operation)) {
          return;
        }
      }
      _preview = next;
      _result = null;
      _phase = SmartImportPhase.ready;
    } catch (failure) {
      if (_current(operation)) {
        _error = smartImportReadFailure(failure, fileName: fileName);
        _phase = previousPhase;
      }
    } finally {
      if (_current(operation)) {
        notifyListeners();
      }
    }
  }

  /// 仅确认就绪且可导入的预览；失败、重复确认或迟到结果返回 false。
  Future<bool> confirm() async {
    final pending = _preview;
    if (_disposed ||
        busy ||
        _phase != SmartImportPhase.ready ||
        pending == null ||
        !pending.canImport) {
      return false;
    }
    final operation = ++_operation;
    _saving = true;
    _phase = SmartImportPhase.saving;
    _error = null;
    notifyListeners();
    try {
      if (!_current(operation)) {
        return false;
      }
      final SmartImportResult outcome;
      if (pending.characterDraft case final draft?) {
        final saved = await characters.saveImport(draft);
        if (!_current(operation)) {
          return false;
        }
        CharacterResourceAdoption adoption;
        try {
          adoption = await adoptCharacter(draft);
        } catch (_) {
          // The character is already committed. Never present a retryable
          // character save failure for an independent resource adoption error.
          adoption = (worldbookLost: draft.card.hasLorebook, regexLost: true);
        }
        if (!_current(operation)) {
          return false;
        }
        outcome = SmartImportResult(
          kind: pending.kind,
          addedCount: saved.added ? 1 : 0,
          skippedCount: saved.added ? 0 : 1,
          character: saved,
          worldbookLost: adoption.worldbookLost,
          regexLost: adoption.regexLost,
        );
      } else {
        final revision = pending.expectedRevision;
        if (revision == null || pending.resources.isEmpty) {
          throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
        }
        await catalog.append(pending.resources, expectedRevision: revision);
        final adopter = PresetCompanionAdopter(catalog);
        for (final preset in pending.resources.whereType<Preset>()) {
          final document = preset.stSource?.document;
          if (document == null) continue;
          try {
            await adopter.adoptRegexScripts(
              presetId: preset.id,
              presetName: preset.name,
              presetBytes: utf8.encode(document),
            );
          } catch (_) {
            // 预设已保存；附带正则收编失败不回滚，也不变成可重试的预设保存失败。
          }
        }
        if (!_current(operation)) {
          return false;
        }
        outcome = SmartImportResult(
          kind: pending.kind,
          addedCount: pending.resources.length,
          skippedCount: 0,
          resources: [
            for (final resource in pending.resources)
              (id: resource.id, kind: resource.kind),
          ],
        );
      }
      _result = outcome;
      _phase = SmartImportPhase.done;
      return true;
    } catch (failure) {
      if (_current(operation)) {
        _error = smartImportSaveFailure(failure, pending.kind);
        _phase = SmartImportPhase.ready;
      }
      return false;
    } finally {
      _saving = false;
      if (!_disposed) {
        // reset can hide an in-flight write but cannot cancel the atomic
        // repository operation; release busy when that operation returns.
        notifyListeners();
      }
    }
  }

  /// 清空显示状态；已经发出的仓储写入不可取消，完成前仍保持 busy。
  void reset() {
    if (_disposed) {
      return;
    }
    _operation++;
    _phase = SmartImportPhase.idle;
    _preview = null;
    _result = null;
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _operation++;
    super.dispose();
  }
}

// 管理角色卡选择、头像替换、导入确认与读取保存状态及错误提示。
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

enum CharacterImportPhase { idle, reading, saving }

class CharacterImportViewModel extends ChangeNotifier {
  CharacterImportViewModel({
    required this._pickCard,
    required this._pickPortrait,
    required this._repository,
    this._afterSave,
  });

  final Future<CharacterImportDraft?> Function() _pickCard;
  final Future<Uint8List?> Function() _pickPortrait;
  final CharacterRepository _repository;

  /// Runs once the card is in the library, new or not, before the import
  /// counts as done: what else the card brings is saved here.
  final Future<void> Function(CharacterImportDraft draft)? _afterSave;
  bool _disposed = false;
  CharacterImportDraft? _draft;
  CharacterImportPhase _phase = CharacterImportPhase.idle;
  String? _error;

  CharacterImportDraft? get draft => _draft;
  CharacterImportPhase get phase => _phase;
  String? get error => _error;
  bool get busy => _phase != CharacterImportPhase.idle;

  Future<void> chooseCard() => _read(_pickCard);

  Future<void> choosePortrait() async {
    final draft = _draft;
    if (_disposed || draft == null) return;
    await _read(() async {
      final portrait = await _pickPortrait();
      return portrait == null ? null : draft.withPortrait(portrait);
    });
  }

  Future<void> _read(Future<CharacterImportDraft?> Function() pick) async {
    if (_disposed || busy) return;
    _begin(CharacterImportPhase.reading);
    try {
      final next = await pick();
      if (_disposed) return;
      if (next != null) _draft = next;
    } on CharacterImportException catch (error) {
      if (_disposed) return;
      _error = switch (error.issue) {
        CharacterImportIssue.unsupported => '请选择 PNG、JSON 或 CHARX 角色卡。',
        CharacterImportIssue.missingCardMetadata =>
          '这张 PNG 不含角色资料，请选择导出的 PNG 角色卡。',
        CharacterImportIssue.invalidCard => '角色资料不完整或无法读取，请重新导出角色卡。',
        CharacterImportIssue.invalidPortrait => '图片损坏或格式不受支持，请换一张图片。',
        CharacterImportIssue.fileTooLarge => '文件或图片尺寸超出限制，请选择较小的文件。',
        CharacterImportIssue.unreadableFile => '无法读取文件，请重新选择。',
      };
    } on Exception {
      if (_disposed) return;
      _error = '无法读取文件，请重新选择。';
    } finally {
      _end();
    }
  }

  Future<SavedCharacter?> confirm() async {
    final draft = _draft;
    if (_disposed || busy || draft == null) return null;
    final lease = draft.importerIsCurrent;
    _begin(CharacterImportPhase.saving);
    try {
      if (_disposed) return null;
      final saved = lease == null
          ? await _repository.saveImport(draft)
          : await _repository.saveImportGuarded(draft, isCurrent: lease);
      if (_disposed) return null;
      try {
        await _afterSave?.call(draft);
      } on Exception {
        // 角色卡已入库；附带资源的失败由调用方各自报告。
      }
      return saved;
    } on Exception {
      if (_disposed) return null;
      _error = lease?.call() == false
          ? '导入插件已停用或更新，请重新选择文件。'
          : '无法保存角色卡，请检查设备存储后重试。';
      return null;
    } finally {
      _end();
    }
  }

  void _begin(CharacterImportPhase phase) {
    _phase = phase;
    _error = null;
    notifyListeners();
  }

  void _end() {
    _phase = CharacterImportPhase.idle;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

// 管理共享气泡样式的已提交值，并为编辑器保留独立的类型化草稿预览。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

import '../../domain/models/custom_bubble_style.dart';
import '../../domain/repositories/custom_style_repository.dart';

enum CustomStyleLoadState { idle, loading, ready, failed }

final class CustomStyleViewModel extends ChangeNotifier
    implements BackupWriterLifecycleOwner {
  CustomStyleViewModel({required this._repository});

  final CustomStyleRepository _repository;
  CustomStyleDocument _document = CustomStyleDocument.empty;
  CustomStyleLoadState _loadState = CustomStyleLoadState.idle;
  Future<void>? _pendingSave;
  bool _disposed = false;
  bool _paused = false;
  bool _retired = false;

  CustomStyleDocument get document => _document;
  CustomBubbleStyle? get style => _document.style;
  CustomStyleLoadState get loadState => _loadState;
  bool get isSaving => _pendingSave != null;
  bool get isWriteFrozen => _paused || _inactive;
  bool get _inactive => _disposed || _retired;

  Future<void> load() async {
    if (_inactive ||
        _loadState == CustomStyleLoadState.loading ||
        _loadState == CustomStyleLoadState.ready) {
      return;
    }
    _loadState = CustomStyleLoadState.loading;
    notifyListeners();
    try {
      final document = await _repository.load();
      if (_inactive) return;
      _document = document;
      _loadState = CustomStyleLoadState.ready;
    } catch (_) {
      if (!_inactive) _loadState = CustomStyleLoadState.failed;
    } finally {
      if (!_inactive) notifyListeners();
    }
  }

  Future<bool> save(CustomStyleDocument next) async {
    if (isWriteFrozen || isSaving || _loadState != CustomStyleLoadState.ready) {
      return false;
    }
    if (next.source == _document.source) return true;
    final completion = Completer<void>();
    _pendingSave = completion.future;
    try {
      notifyListeners();
      if (isWriteFrozen) return false;
      await _repository.save(next);
      if (_inactive) return false;
      _document = next;
      return true;
    } catch (_) {
      return false;
    } finally {
      _pendingSave = null;
      completion.complete();
      if (!_inactive) notifyListeners();
    }
  }

  @override
  void pauseForBackup() {
    if (_inactive || _paused) return;
    _paused = true;
    _notifyOutsideBuild();
  }

  @override
  Future<void> drainForBackup() async {
    await _pendingSave;
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (_inactive || !_paused) return;
    _paused = false;
    notifyListeners();
  }

  @override
  void retireAfterRestore() {
    if (_inactive) return;
    _paused = true;
    _retired = true;
    _notifyOutsideBuild();
  }

  void _notifyOutsideBuild() {
    if (_disposed) return;
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        scheduler.addPostFrameCallback((_) {
          if (!_disposed) notifyListeners();
        });
        return;
      }
    } on AssertionError {
      // 纯 Dart 环境未初始化 SchedulerBinding 时直接同步通知。
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final class CustomStyleDraft {
  const CustomStyleDraft._({
    required this.source,
    this.document,
    this.preview,
    this.error,
  });

  CustomStyleDraft.fromDocument(CustomStyleDocument saved)
    : this._(source: saved.source, document: saved, preview: saved.style);

  final String source;
  final CustomStyleDocument? document;
  final CustomBubbleStyle? preview;
  final String? error;

  CustomStyleDraft edit(String source) {
    try {
      final document = CustomStyleDocument.parse(source);
      return CustomStyleDraft._(
        source: source,
        document: document,
        preview: document.style,
      );
    } on FormatException catch (failure) {
      return CustomStyleDraft._(
        source: source,
        preview: preview,
        error: failure.message,
      );
    }
  }
}

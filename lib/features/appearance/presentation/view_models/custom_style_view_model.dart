// 管理共享气泡样式的已提交值，并为编辑器保留独立的类型化草稿预览。
import 'package:flutter/foundation.dart';

import '../../domain/models/custom_bubble_style.dart';
import '../../domain/repositories/custom_style_repository.dart';

enum CustomStyleLoadState { idle, loading, ready, failed }

final class CustomStyleViewModel extends ChangeNotifier {
  CustomStyleViewModel({required CustomStyleRepository repository})
    : _repository = repository;

  final CustomStyleRepository _repository;
  CustomStyleDocument _document = CustomStyleDocument.empty;
  CustomStyleLoadState _loadState = CustomStyleLoadState.idle;
  bool _isSaving = false;
  bool _disposed = false;

  CustomStyleDocument get document => _document;
  CustomBubbleStyle? get style => _document.style;
  CustomStyleLoadState get loadState => _loadState;
  bool get isSaving => _isSaving;

  Future<void> load() async {
    if (_disposed ||
        _loadState == CustomStyleLoadState.loading ||
        _loadState == CustomStyleLoadState.ready) {
      return;
    }
    _loadState = CustomStyleLoadState.loading;
    notifyListeners();
    try {
      final document = await _repository.load();
      if (_disposed) return;
      _document = document;
      _loadState = CustomStyleLoadState.ready;
    } catch (_) {
      if (!_disposed) _loadState = CustomStyleLoadState.failed;
    } finally {
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> save(CustomStyleDocument next) async {
    if (_disposed || _isSaving || _loadState != CustomStyleLoadState.ready) {
      return false;
    }
    if (next.source == _document.source) return true;
    _isSaving = true;
    notifyListeners();
    try {
      await _repository.save(next);
      if (_disposed) return false;
      _document = next;
      return true;
    } catch (_) {
      return false;
    } finally {
      _isSaving = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final class CustomStyleDraft {
  const CustomStyleDraft._({this.document, this.preview, this.error});

  CustomStyleDraft.fromDocument(CustomStyleDocument saved)
    : this._(document: saved, preview: saved.style);

  final CustomStyleDocument? document;
  final CustomBubbleStyle? preview;
  final String? error;

  CustomStyleDraft edit(String source) {
    try {
      return CustomStyleDraft.fromDocument(CustomStyleDocument.parse(source));
    } on FormatException catch (failure) {
      return CustomStyleDraft._(preview: preview, error: failure.message);
    }
  }
}

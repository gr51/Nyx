// 管理首次引导阶段、角色选择、模型配置摘要与完成状态保存。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

import '../../domain/repositories/onboarding_repository.dart';

enum OnboardingPhase { loading, welcome, complete }

/// Owns first-use state; navigation and connection storage stay in the app.
final class OnboardingViewModel extends ChangeNotifier {
  OnboardingViewModel({
    required this._repository,
    required this._loadConfiguredModel,
    this._characters,
  });

  final OnboardingRepository _repository;
  final CharacterRepository? _characters;
  final Future<String?> Function() _loadConfiguredModel;
  OnboardingPhase _phase = OnboardingPhase.loading;
  CharacterCard? _selectedCharacter;
  String? _modelId;
  String? _error;
  bool _busy = false;
  bool _modelLoading = false;
  bool _modelLoadFailed = false;
  bool _completionSaved = false;
  bool _disposed = false;
  int _loadRequest = 0;
  int _modelRequest = 0;
  int _selectionRequest = 0;

  OnboardingPhase get phase => _phase;
  CharacterCard? get selectedCharacter => _selectedCharacter;
  String? get modelId => _modelId;
  String? get error => _error;
  bool get busy => _busy;
  bool get modelLoading => _modelLoading;
  bool get modelLoadFailed => _modelLoadFailed;

  Future<void> load() async {
    if (_disposed || _busy) return;
    final request = ++_loadRequest;
    try {
      final complete = await _repository.hasCompleted();
      if (_disposed || request != _loadRequest) return;
      if (complete) _completionSaved = true;
      _phase = complete ? OnboardingPhase.complete : OnboardingPhase.welcome;
      _error = null;
      notifyListeners();
      if (!complete) unawaited(refreshModel());
    } on Exception {
      if (_disposed || request != _loadRequest) return;
      // Storage failure must not leave a blank screen or erase existing data.
      _phase = OnboardingPhase.welcome;
      _error = '无法读取引导状态。完成设置后可重新尝试进入 Nyx。';
      notifyListeners();
      unawaited(refreshModel());
    }
  }

  Future<void> refreshModel() async {
    if (_disposed) return;
    final request = ++_modelRequest;
    _modelLoading = true;
    _modelLoadFailed = false;
    notifyListeners();
    try {
      final model = await _loadConfiguredModel();
      if (_disposed || request != _modelRequest) return;
      _modelId = model;
    } on Exception {
      if (_disposed || request != _modelRequest) return;
      _modelId = null;
      _modelLoadFailed = true;
    } finally {
      if (!_disposed && request == _modelRequest) {
        _modelLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> selectCharacter(CharacterCard character) async {
    final request = ++_selectionRequest;
    if (_disposed || _phase != OnboardingPhase.welcome) return;
    bool current() => !_disposed && _phase == OnboardingPhase.welcome &&
        request == _selectionRequest;
    void select(CharacterCard latest) {
      if (!current() || latest.id != character.id) return;
      _selectedCharacter = latest;
      _error = null;
      notifyListeners();
    }
    if (!character.isLibraryManaged) { select(character); return; }
    try {
      final repository = _characters;
      final available = repository != null &&
          await repository.withAvailableImported(character.id, select);
      if (current() && !available) {
        _selectedCharacter = null;
        _error = '角色已移除或不可用，请重新选择。';
        notifyListeners();
      }
    } on Exception {
      if (current()) {
        _selectedCharacter = null;
        _error = '无法读取角色，请重新选择后重试。';
        notifyListeners();
      }
    }
  }

  void setConfiguredModel(String modelId) {
    if (_disposed) return;
    // A successful save wins over an earlier in-flight read.
    _modelRequest++;
    _modelId = modelId;
    _modelLoading = false;
    _modelLoadFailed = false;
    notifyListeners();
  }

  Future<void> runSetup(Future<void> Function() action) async {
    if (_disposed || _busy || _phase != OnboardingPhase.welcome) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await action();
    } on Exception {
      if (!_disposed) {
        _error = '无法打开设置。请重试，已有角色和模型配置不会被删除。';
      }
    } finally {
      if (!_disposed) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  void reopen() {
    if (_disposed || _busy) return;
    _loadRequest++;
    _phase = OnboardingPhase.welcome;
    _error = null;
    notifyListeners();
    unawaited(refreshModel());
  }

  Future<void> complete() async {
    if (_disposed || _busy || _phase != OnboardingPhase.welcome) return;
    _loadRequest++;
    _selectionRequest++;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      if (!_completionSaved) {
        await _repository.markCompleted();
        _completionSaved = true;
      }
      if (_disposed) return;
      _loadRequest++;
      _phase = OnboardingPhase.complete;
    } on Exception {
      if (!_disposed) {
        _error = '无法保存引导状态。请重试，已有角色和模型配置不会被删除。';
      }
    } finally {
      if (!_disposed) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _loadRequest++;
    _modelRequest++;
    _selectionRequest++;
    super.dispose();
  }
}

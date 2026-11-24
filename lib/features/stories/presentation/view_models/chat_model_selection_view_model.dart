// 只读加载会话模型选择目录和摘要，丢弃关闭后的迟到配置响应。
import 'package:flutter/foundation.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

final class ChatModelSelectionViewModel extends ChangeNotifier {
  ChatModelSelectionViewModel(this._repository);
  final ModelConnectionRepository _repository;
  ModelConfiguration? configuration;
  bool loading = false;
  bool loadFailed = false;
  int _request = 0;
  bool _disposed = false;

  Future<void> load() async {
    if (_disposed) return;
    final request = ++_request;
    loading = true;
    loadFailed = false;
    notifyListeners();
    try {
      final value = await _repository.loadConfiguration();
      if (!_disposed && request == _request) configuration = value;
    } catch (_) {
      if (!_disposed && request == _request) loadFailed = true;
    } finally {
      if (!_disposed && request == _request) {
        loading = false;
        notifyListeners();
      }
    }
  }

  bool available(ModelTarget? target) => switch (target) {
    null => configuration != null,
    DirectModelTarget(:final reference) =>
      configuration?.containsModel(reference) ?? false,
    RoutingModelTarget(:final groupId) =>
      configuration?.group(groupId)?.members.isNotEmpty ?? false,
  };

  String label(ModelTarget? override) {
    if (loadFailed) return '无法读取模型配置';
    if (configuration == null) return '读取模型配置';
    final target = override ?? configuration!.currentTarget;
    return configuration!.label(target) ??
        (target == null ? '未选择模型' : '当前选择不可用');
  }

  @override
  void dispose() {
    _disposed = true;
    _request++;
    super.dispose();
  }
}

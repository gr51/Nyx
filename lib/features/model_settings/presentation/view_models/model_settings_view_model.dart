// 管理模型配置列表与显式目标切换，只在提交验证成功后更新当前快照。
import 'package:flutter/foundation.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/services/model_configuration_validation.dart';
import 'model_configuration_feedback.dart';

final class ModelSettingsViewModel extends ChangeNotifier {
  ModelSettingsViewModel({required this._repository});

  final ModelConnectionRepository _repository;
  ModelConfiguration? _configuration;
  bool _loading = false;
  bool _saving = false;
  bool _disposed = false;
  String? _error;

  ModelConfiguration get configuration =>
      _configuration ?? ModelConfiguration();
  bool get loading => _loading;
  bool get saving => _saving;
  bool get busy => _loading || _saving;
  bool get loaded => _configuration != null;
  bool get loadFailed => !loaded && _error != null;
  String? get error => _error;

  Future<void> load() async {
    if (_disposed || busy) return;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final value = await _repository.loadConfiguration();
      ModelConfigurationValidation.check(value);
      if (!_disposed) _configuration = value;
    } catch (error) {
      if (!_disposed) _error = configurationMessage(error, loading: true);
    } finally {
      if (!_disposed) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<ModelConfiguration?> commit(ModelConfiguration draft) async {
    if (_disposed || busy || !loaded) return null;
    _saving = true;
    _error = null;
    notifyListeners();
    try {
      ModelConfigurationValidation.check(draft);
      final saved = await _repository.commitConfiguration(
        draft,
        expectedRevision: draft.revision,
      );
      if (_disposed) return null;
      _configuration = saved;
      return saved;
    } catch (error) {
      if (!_disposed) _error = configurationMessage(error);
      return null;
    } finally {
      if (!_disposed) {
        _saving = false;
        notifyListeners();
      }
    }
  }

  Future<ModelConfiguration?> select(ModelTarget? target) =>
      commit(configuration.select(target));

  Future<ModelConfiguration?> pickMember(
    ModelRoutingGroup group,
    ModelReference member,
  ) => commit(
    configuration.putGroup(
      ModelRoutingGroup(
        id: group.id,
        name: group.name,
        members: group.members,
        strategy: group.strategy,
        picked: member,
        maxAttempts: group.maxAttempts,
        version: group.version,
      ),
    ),
  );

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

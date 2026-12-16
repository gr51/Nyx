// 管理路由独立草稿、显式手动成员与排序，提交前验证成员和请求预算。
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_configuration_failure.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/services/model_configuration_validation.dart';
import 'model_configuration_feedback.dart';
import 'model_copy_name.dart';

String routingStrategyLabel(
  ModelRoutingStrategy strategy, [
  BuildContext? context,
]) {
  String tr(String zh, String en) =>
      context == null ? zh : NyxStrings.tr(context, zh, en);
  return switch (strategy) {
    ModelRoutingStrategy.manual => tr('手动指定', 'Manual'),
    ModelRoutingStrategy.roundRobin => tr('轮询', 'Round-robin'),
    ModelRoutingStrategy.ordered => tr('按序备用', 'Ordered fallback'),
  };
}

final class ModelRoutingViewModel extends ChangeNotifier {
  ModelRoutingViewModel({
    required this.repository,
    required ModelConfiguration configuration,
    ModelRoutingGroup? group,
    bool duplicate = false,
  }) : assert(!duplicate || group != null),
       _base = configuration,
       id = duplicate || group == null ? 'route-${newOpaqueId()}' : group.id {
    _assign(duplicate ? null : group);
    if (duplicate && group != null) {
      name.text = modelCopyName(
        group.name,
        configuration.groups.map((item) => item.name),
      );
      _members = [...group.members];
      _strategy = group.strategy;
      _picked = group.picked;
      _maxAttempts = group.maxAttempts;
    }
    name.addListener(_edit);
  }

  final ModelConnectionRepository repository;
  final String id;
  final name = TextEditingController();
  ModelConfiguration _base;
  String _originalName = '';
  ModelRoutingGroup? _original;
  List<ModelReference> _members = [];
  ModelRoutingStrategy _strategy = ModelRoutingStrategy.manual;
  ModelReference? _picked;
  int _maxAttempts = 1;
  bool _useDefaultAttempts = false;
  bool _disposed = false, _saving = false, _assigning = false;
  bool conflict = false;
  String? nameError, membersError, attemptsError, saveError;

  ModelConfiguration get configuration => _base;
  List<ModelReference> get members => List.unmodifiable(_members);
  ModelRoutingStrategy get strategy => _strategy;
  ModelReference? get picked => _picked;
  int get maxAttempts => _maxAttempts;
  int get attemptsLimit => _members.length.clamp(1, 8);
  bool get saving => _saving;
  bool get dirty =>
      name.text != _originalName ||
      !listEquals(_members, _original?.members ?? const []) ||
      _strategy != (_original?.strategy ?? ModelRoutingStrategy.manual) ||
      _picked != _original?.picked ||
      _maxAttempts != (_original?.maxAttempts ?? 1);

  void _assign(ModelRoutingGroup? group) {
    _assigning = true;
    _original = group;
    name.text = _originalName = group?.name ?? '';
    _members = [...?group?.members];
    _strategy = group?.strategy ?? ModelRoutingStrategy.manual;
    _picked = group?.picked;
    _maxAttempts = group?.maxAttempts ?? 1;
    _useDefaultAttempts = false;
    _assigning = false;
  }

  void _edit() {
    if (_disposed || _assigning) return;
    nameError = saveError = null;
    notifyListeners();
  }

  void setStrategy(ModelRoutingStrategy value) {
    if (_disposed || saving || _strategy == value) return;
    _strategy = value;
    _useDefaultAttempts = value == ModelRoutingStrategy.ordered;
    _maxAttempts = _useDefaultAttempts ? 2.clamp(1, attemptsLimit) : 1;
    membersError = attemptsError = saveError = null;
    notifyListeners();
  }

  void setMaxAttempts(int value) {
    if (_disposed || saving) return;
    _maxAttempts = value;
    _useDefaultAttempts = false;
    attemptsError = saveError = null;
    notifyListeners();
  }

  bool addMembers(List<ModelReference> values) {
    if (_disposed || saving) return false;
    final next = <ModelReference>{..._members, ...values};
    if (next.length > 8 || next.any((ref) => !_base.containsModel(ref))) {
      membersError = '选择 1 至 8 个已添加的模型。';
      notifyListeners();
      return false;
    }
    _members = next.toList();
    if (_useDefaultAttempts) _maxAttempts = 2.clamp(1, attemptsLimit);
    membersError = saveError = null;
    notifyListeners();
    return true;
  }

  void pick(ModelReference reference) {
    if (_disposed || saving || !_members.contains(reference)) return;
    _picked = reference;
    membersError = saveError = null;
    notifyListeners();
  }

  void remove(ModelReference reference) {
    if (_disposed || saving) return;
    _members.remove(reference);
    // Never silently pick a replacement for a removed manual member.
    if (_picked == reference) _picked = null;
    if (_maxAttempts > attemptsLimit) _maxAttempts = attemptsLimit;
    membersError = saveError = null;
    notifyListeners();
  }

  void move(int oldIndex, int newIndex) {
    if (_disposed ||
        saving ||
        oldIndex < 0 ||
        oldIndex >= _members.length ||
        newIndex < 0 ||
        newIndex >= _members.length ||
        oldIndex == newIndex) {
      return;
    }
    final member = _members.removeAt(oldIndex);
    _members.insert(newIndex, member);
    saveError = null;
    notifyListeners();
  }

  void reorder(int oldIndex, int newIndex) =>
      move(oldIndex, newIndex > oldIndex ? newIndex - 1 : newIndex);

  Future<ModelConfiguration?> save() async {
    if (_disposed || saving) return null;
    nameError = membersError = attemptsError = saveError = null;
    String? normalizedName;
    try {
      normalizedName = ModelConfigurationValidation.name(name.text);
    } catch (_) {
      nameError = '填写名称，最多 80 字符。';
    }
    if (_members.isEmpty || _members.length > 8) {
      membersError = '选择 1 至 8 个模型。';
    } else if (_strategy == ModelRoutingStrategy.manual &&
        !_members.contains(_picked)) {
      membersError = '选择一个手动使用的模型。';
    }
    if (_maxAttempts < 1 || _maxAttempts > attemptsLimit) {
      attemptsError = '最多请求须在 1 至 $attemptsLimit 之间。';
    }
    if (nameError != null || membersError != null || attemptsError != null) {
      notifyListeners();
      return null;
    }
    final group = ModelRoutingGroup(
      id: id,
      name: normalizedName!,
      members: _members,
      strategy: _strategy,
      picked: _picked,
      maxAttempts: _maxAttempts,
      version: _original?.version ?? 1,
    );
    final draft = _base.putGroup(group);
    final inputName = name.text;
    _saving = true;
    notifyListeners();
    try {
      ModelConfigurationValidation.check(draft);
      final saved = await repository.commitConfiguration(
        draft,
        expectedRevision: _base.revision,
      );
      if (_disposed) return null;
      _base = saved;
      _original = saved.group(id);
      _originalName = group.name;
      if (name.text == inputName &&
          listEquals(_members, group.members) &&
          _strategy == group.strategy &&
          _picked == group.picked &&
          _maxAttempts == group.maxAttempts) {
        _assign(_original);
      }
      conflict = false;
      return saved;
    } catch (error) {
      if (!_disposed) {
        saveError = configurationMessage(error);
        conflict =
            error is ModelConfigurationFailure &&
            error.kind == ModelConfigurationFailureKind.conflict;
      }
      return null;
    } finally {
      if (!_disposed) {
        _saving = false;
        notifyListeners();
      }
    }
  }

  Future<void> reload() async {
    if (_disposed || saving) return;
    _saving = true;
    notifyListeners();
    try {
      final next = await repository.loadConfiguration();
      ModelConfigurationValidation.check(next);
      if (!_disposed) {
        _base = next;
        _assign(next.group(id));
        saveError = null;
        conflict = false;
      }
    } catch (error) {
      if (!_disposed) saveError = configurationMessage(error, loading: true);
    } finally {
      if (!_disposed) {
        _saving = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    name.dispose();
    super.dispose();
  }
}

// 管理当前会话的规则包、导入预览、空跑结果及提交状态。
import 'package:flutter/foundation.dart';

import '../../domain/models/rule_definition.dart';
import '../../domain/models/variable_schema.dart';
import '../../domain/repositories/rule_repository.dart';
import '../../domain/services/rule_engine.dart';
import '../../domain/services/rule_import_detector.dart';

final class RulesViewModel extends ChangeNotifier {
  RulesViewModel({
    required this.sessionId,
    this.repository,
    RulePack? initialPack,
    this._engine = const RuleEngine(),
    this._importDetector = const RuleImportDetector(),
  }) : _ready = repository == null,
       _initialPack = (initialPack ?? _emptyPack).frozenCopy() {
    _pack = _initialPack;
  }

  static const _emptyPack = RulePack(
    id: 'session_rules',
    name: '会话原生规则',
    variableSchema: VariableSchemaSet(id: 'session_schema'),
  );

  final String sessionId;
  final RuleRepository? repository;
  final RuleEngine _engine;
  final RuleImportDetector _importDetector;
  final RulePack _initialPack;

  late RulePack _pack;
  int? _revision;
  bool _busy = false;
  bool _ready;
  bool _disposed = false;
  String? _error;
  RuleImportDetectionResult? _importPreview;
  RuleExecutionResult? _dryRunResult;

  RulePack get pack => _pack;
  List<VariableFieldSchema> get schemaFields => _pack.variableSchema.fields;
  List<RuleDefinition> get rules => _pack.rules;
  bool get busy => _busy;
  bool get canEdit => _ready && !_busy && !_disposed;
  String? get error => _error;
  RuleImportDetectionResult? get importPreview => _importPreview;
  RuleExecutionResult? get dryRunResult => _dryRunResult;

  Future<void> load() async {
    final repo = repository;
    if (repo == null || _busy || _disposed) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final stored = await repo.loadPack(sessionId);
      if (_disposed) return;
      final loaded = stored?.pack.frozenCopy() ?? _initialPack;
      loaded.validate();
      _pack = loaded;
      _revision = stored?.revision;
      _dryRunResult = null;
      _ready = true;
    } catch (error) {
      if (_disposed) return;
      _ready = false;
      _error = _failure('加载规则失败', error);
    } finally {
      _finish();
    }
  }

  Future<bool> toggleRule(String ruleId, bool enabled) => _updatePack(
    _pack.copyWith(
      rules: [
        for (final rule in _pack.rules)
          if (rule.id == ruleId) rule.copyWith(enabled: enabled) else rule,
      ],
    ),
  );

  Future<bool> addRule(RuleDefinition rule) =>
      _updatePack(_pack.copyWith(rules: [..._pack.rules, rule]));

  Future<bool> updateRule(RuleDefinition updated) => _updatePack(
    _pack.copyWith(
      rules: [
        for (final rule in _pack.rules)
          if (rule.id == updated.id) updated else rule,
      ],
    ),
  );

  Future<bool> deleteRule(String ruleId) => _updatePack(
    _pack.copyWith(
      rules: _pack.rules.where((rule) => rule.id != ruleId).toList(),
    ),
  );

  Future<bool> addSchemaField(VariableFieldSchema field) => _updatePack(
    _pack.copyWith(
      variableSchema: _pack.variableSchema.copyWith(
        fields: [
          for (final current in schemaFields)
            if (current.key == field.key) field else current,
          if (_pack.variableSchema.fieldByKey(field.key) == null) field,
        ],
      ),
    ),
  );

  Future<bool> deleteSchemaField(String key) => _updatePack(
    _pack.copyWith(
      variableSchema: _pack.variableSchema.copyWith(
        fields: schemaFields.where((field) => field.key != key).toList(),
      ),
    ),
  );

  RuleImportDetectionResult detectDraft(String rawText) {
    final result = _importDetector.detectFromText(rawText);
    if (!_disposed) {
      _importPreview = result;
      notifyListeners();
    }
    return result;
  }

  Future<bool> applyImportPreview() async {
    final preview = _importPreview;
    if (!canEdit || preview == null) return false;
    final mergedFields = <String, VariableFieldSchema>{
      for (final field in schemaFields) field.key: field,
    };
    for (final field in preview.draftPack.variableSchema.fields) {
      mergedFields.putIfAbsent(field.key, () => field);
    }
    final existingIds = rules.map((rule) => rule.id).toSet();
    final mergedRules = [
      ...rules,
      for (final rule in preview.draftPack.rules)
        if (existingIds.add(rule.id)) rule,
    ];
    final saved =
        mergedFields.length == schemaFields.length &&
            mergedRules.length == rules.length ||
        await _updatePack(
          _pack.copyWith(
            variableSchema: _pack.variableSchema.copyWith(
              fields: mergedFields.values.toList(),
            ),
            rules: mergedRules,
          ),
        );
    if (saved && identical(preview, _importPreview)) clearImportPreview();
    return saved;
  }

  void clearImportPreview() {
    if (_disposed) return;
    _importPreview = null;
    notifyListeners();
  }

  RuleExecutionResult runDryTest({
    RuleTriggerEvent event = RuleTriggerEvent.beforeSend,
    String messageText = '',
    Map<String, Object?> variables = const {},
    Map<String, Object?> eventPayload = const {},
    int swipeIndex = 0,
    int? totalPromptBudget,
  }) {
    final result = _engine.evaluate(
      pack: _pack,
      event: event,
      context: RuleExecutionContext(
        variables: variables,
        messageText: messageText,
        eventPayload: eventPayload,
        swipeIndex: swipeIndex,
        totalPromptBudget: totalPromptBudget,
      ),
    );
    if (!_disposed) {
      _dryRunResult = result;
      notifyListeners();
    }
    return result;
  }

  Future<bool> _updatePack(RulePack next) async {
    if (!canEdit) return false;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final snapshot = next.frozenCopy();
      snapshot.validate();
      final revision = await repository?.savePack(
        sessionId,
        snapshot,
        expectedRevision: _revision,
      );
      if (_disposed) return false;
      _revision = revision;
      _pack = snapshot;
      _dryRunResult = null;
      return true;
    } catch (error) {
      if (!_disposed) _error = _failure('保存规则失败', error);
      return false;
    } finally {
      _finish();
    }
  }

  String _failure(String title, Object error) =>
      error is FormatException ? '$title：${error.message}' : '$title，请重试或重新加载。';

  void _finish() {
    _busy = false;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

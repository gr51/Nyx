// 开场选择插件的会话状态：草稿选择、确认写入变量与私有存储、重置重选和开局设定提示片段。
import 'dart:convert';

import '../../../plugins/domain/extensions/nyx_plugin_extensions.dart';
import '../models/opening_selector_config.dart';
import 'native_card_json.dart';
import 'native_card_plugin_runtime.dart';

final class OpeningSelectorController
    extends NativeCardPluginRuntime<OpeningSelectorConfig> {
  OpeningSelectorController(super.nyx);

  static const storageKey = 'opening.state';
  static const injectPromptSetting = 'injectPrompt';

  /// 会话设置关闭注入时不向请求追加开局设定。
  bool get injectPrompt => settings[injectPromptSetting] != false;

  /// 当前编辑中的选择：维度 ID → 选项 ID 集合。
  final Map<String, Set<String>> draft = {};

  /// 已确认的选择；null 表示尚未开局。
  Map<String, List<String>>? confirmed;

  /// 会话里已有用户发言。
  bool started = false;

  /// 上次确认写入的变量键，重置或重选时删除。
  List<String> _writtenKeys = const [];

  @override
  String get configAlias => 'nyx.opening_selector';

  @override
  OpeningSelectorConfig parseConfig(Object raw) => OpeningSelectorConfig.parse(raw);

  bool get isConfirmed => confirmed != null;

  /// 会话未开始且尚未确认时应主动提示选择。
  bool get pending => config != null && !isConfirmed && !started;

  @override
  Future<void> start() async {
    listen('chat.message.accepted', _refreshStarted);
    await super.start();
  }

  @override
  Future<void> onConfigLoaded() async {
    final config = this.config;
    draft.clear();
    confirmed = null;
    _writtenKeys = const [];
    if (config == null) return;
    final stored = _decodeState(await nyx.storage.get(storageKey));
    if (disposed) return;
    if (stored != null) {
      final selection = _sanitize(config, stored.$1);
      if (selection != null) {
        confirmed = selection;
        _writtenKeys = stored.$2;
      }
    }
    _resetDraft(config);
    await _refreshStarted(render: false);
  }

  Future<void> _refreshStarted({bool render = true}) async {
    final messages = await nyx.chat.readMessages(limit: 64);
    if (disposed) return;
    final next = messages.any((m) => m.role == 'user' && !m.hidden);
    if (next == started) return;
    started = next;
    if (render) {
      this.render();
      notify();
    }
  }

  void _resetDraft(OpeningSelectorConfig config) {
    draft.clear();
    for (final dimension in config.dimensions) {
      draft[dimension.id] = {...confirmed?[dimension.id] ?? dimension.defaults};
    }
  }

  void select(String dimensionId, Set<String> optionIds) {
    final dimension = config?.dimension(dimensionId);
    if (dimension == null) return;
    draft[dimensionId] = {
      for (final id in optionIds)
        if (dimension.option(id) != null) id,
    }.take(dimension.limit).toSet();
    notify();
  }

  /// 未满足必选维度的标签；为空才可确认。
  List<String> get missing => [
    for (final dimension in config?.dimensions ?? const <OpeningDimension>[])
      if (dimension.required && (draft[dimension.id]?.isEmpty ?? true)) dimension.label,
  ];

  /// 草稿与已确认选择不同（或尚未确认）。
  bool get dirty {
    final current = confirmed;
    if (current == null) return true;
    for (final entry in draft.entries) {
      final saved = current[entry.key] ?? const [];
      if (saved.length != entry.value.length || !saved.every(entry.value.contains)) {
        return true;
      }
    }
    return false;
  }

  Future<void> confirm() async {
    final config = this.config;
    if (config == null || missing.isNotEmpty) return;
    final selection = {
      for (final dimension in config.dimensions)
        dimension.id: [
          for (final option in dimension.options)
            if (draft[dimension.id]?.contains(option.id) ?? false) option.id,
        ],
    };
    final patch = <String, Object?>{};
    for (final dimension in config.dimensions) {
      for (final id in selection[dimension.id]!) {
        patch.addAll(dimension.option(id)!.variables);
      }
    }
    final written = [...patch.keys, config.selectionVariable];
    await commit(() async {
      final previous = _writtenKeys;
      await updateChatVariables((scope) {
        for (final key in previous) {
          writeVariablePath(scope, key, null);
        }
        for (final entry in patch.entries) {
          writeVariablePath(scope, entry.key, jsonCopy(entry.value));
        }
        writeVariablePath(scope, config.selectionVariable, selection);
      });
      await nyx.storage.set(
        storageKey,
        jsonEncode({'selection': selection, 'writtenKeys': written}),
      );
      confirmed = selection;
      _writtenKeys = written;
    });
  }

  /// 撤回上次确认写入的变量与选择状态，回到默认草稿。
  Future<void> reset() async {
    final config = this.config;
    if (config == null) return;
    await commit(() async {
      final previous = {..._writtenKeys, config.selectionVariable};
      await updateChatVariables((scope) {
        for (final key in previous) {
          writeVariablePath(scope, key, null);
        }
      });
      await nyx.storage.set(storageKey, '{}');
      confirmed = null;
      _writtenKeys = const [];
      _resetDraft(config);
    });
  }

  /// 已确认选择对应的开局设定片段；未确认时为 null。
  String? promptFragment() {
    final config = this.config;
    final selection = confirmed;
    if (config == null || selection == null) return null;
    final lines = <String>[];
    for (final dimension in config.dimensions) {
      final options = [
        for (final id in selection[dimension.id] ?? const <String>[])
          ?dimension.option(id),
      ];
      if (options.isEmpty) continue;
      lines.add('- ${dimension.label}：${options.map((o) => o.label).join('、')}');
      for (final option in options) {
        if (option.prompt case final prompt?) lines.add('  $prompt');
      }
    }
    if (lines.isEmpty) return null;
    return '[${config.promptHeader}]\n${lines.join('\n')}';
  }

  /// 已确认选择的单行摘要。
  String? summary() {
    final config = this.config;
    final selection = confirmed;
    if (config == null || selection == null) return null;
    return [
      for (final dimension in config.dimensions)
        for (final id in selection[dimension.id] ?? const <String>[])
          ?dimension.option(id)?.label,
    ].join(' · ');
  }

  static (Map<String, Object?>, List<String>)? _decodeState(String? raw) {
    if (raw == null) return null;
    try {
      final json = readMap(jsonDecode(raw));
      final selection = readMap(json?['selection']);
      if (selection == null) return null;
      final keys = [
        for (final key in readList(json?['writtenKeys'], 256))
          if (isNativeCardVariableKey(key)) key as String,
      ];
      return (selection, keys);
    } on FormatException {
      return null;
    }
  }

  /// 卡片配置更新后丢弃已不存在的维度与选项。
  static Map<String, List<String>>? _sanitize(
    OpeningSelectorConfig config,
    Map<String, Object?> raw,
  ) {
    final result = <String, List<String>>{};
    for (final dimension in config.dimensions) {
      result[dimension.id] = [
        for (final id in readList(raw[dimension.id], dimension.options.length))
          if (id is String && dimension.option(id) != null) id,
      ].take(dimension.limit).toList();
    }
    return result.values.any((ids) => ids.isNotEmpty) ? result : null;
  }
}

/// 插件提示词处理器：在片段末尾追加已确认的开局设定。
final class OpeningSelectorPromptProcessor implements NyxPromptProcessor {
  OpeningSelectorPromptProcessor(this.controller);
  final OpeningSelectorController controller;

  @override
  String get id => 'opening-selection';
  @override
  int get priority => 20;

  @override
  List<String> process(List<String> fragments) {
    final fragment = controller.disposed || !controller.injectPrompt
        ? null
        : controller.promptFragment();
    return fragment == null ? fragments : [...fragments, fragment];
  }
}

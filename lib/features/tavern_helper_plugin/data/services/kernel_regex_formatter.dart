// 将显式正则格式化请求限制在当前会话绑定规则内，复用有界异步执行器并检查撤销租约。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

import 'tavern_native_host_bridge.dart';
import 'tavern_protocol.dart';

import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';

/// The host owns the session identity and permission check. These callbacks
/// must refer to that captured session, not silently follow another session.
final class KernelRegexFormatter {
  KernelRegexFormatter({
    required this._resources,
    required RegexMatcher matcher,
    required this._ruleIds,
    required this._macros,
    required this._isCurrent,
    required this._selection,
  }) : _rewriter = RegexRewriter(
         matcher,
         order: RegexExecutionOrder.globalPresetScoped,
       );

  static const method = 'regex.format';

  final ResourceCatalogRepository _resources;
  final RegexRewriter _rewriter;
  final List<String> Function() _ruleIds;
  final MacroContext Function() _macros;
  final bool Function() _isCurrent;
  final ChatResourceSelection Function() _selection;

  /// Internal asynchronous transport for the public formatter's arguments.
  /// It is not a synchronous JS bridge and must not be advertised as one.
  Future<Map<String, Object?>> dispatch(
    String name,
    Map<String, Object?> params, {
    required TavernWriteLease lease,
  }) async {
    _check(lease);
    if (name != method) TavernProtocol.fail(TavernError.unavailable);
    final input = TavernProtocol.object(params);
    TavernProtocol.keys(input, {
      'text',
      'source',
      'destination',
      if (input.containsKey('options')) 'options',
    });
    final text = input['text'];
    if (text is! String) TavernProtocol.fail(TavernError.invalid);
    final source = switch (input['source']) {
      'user_input' => RegexPlacement.userInput,
      'ai_output' => RegexPlacement.aiOutput,
      'slash_command' => RegexPlacement.slashCommand,
      'world_info' => RegexPlacement.worldInfo,
      'reasoning' => RegexPlacement.reasoning,
      _ => TavernProtocol.fail(TavernError.invalid),
    };
    final destination = switch (input['destination']) {
      'display' => RegexDestination.display,
      'prompt' => RegexDestination.prompt,
      _ => TavernProtocol.fail(TavernError.invalid),
    };
    final options = input.containsKey('options')
        ? TavernProtocol.object(input['options'])
        : const <String, Object?>{};
    TavernProtocol.keys(options, {
      if (options.containsKey('depth')) 'depth',
      if (options.containsKey('character_name')) 'character_name',
    });
    final depth = options['depth'];
    if (options.containsKey('depth') && (depth is! num || !depth.isFinite)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final characterName = options['character_name'];
    if (options.containsKey('character_name') && characterName is! String) {
      TavernProtocol.fail(TavernError.invalid);
    }

    final selection = _selection();
    final ids = List<String>.unmodifiable(_ruleIds());
    var macros = _macros();
    if (characterName is String) {
      macros = MacroContext(
        charName: characterName,
        userName: macros.userName,
        values: macros.values,
        now: macros.now,
        random: macros.random,
        stableSeed: macros.stableSeed,
        repeatable: macros.repeatable,
      );
    }
    try {
      final rules = <RegexRule>[];
      if (ids.isNotEmpty) {
        final global = await _resources.read();
        _check(lease, ids);
        if (_selection() != selection) TavernProtocol.fail(TavernError.stale);
        final catalog = selection.effectiveCatalog(global);
        final byId = {for (final rule in catalog.regexRules) rule.id: rule};
        for (final id in ids) {
          final rule = byId[id];
          if (rule != null) rules.add(rule);
        }
      }
      final result = await _rewriter.formatAsTavernRegexedString(
        text,
        rules,
        source: source,
        destination: destination,
        depth: depth as num?,
        macros: macros,
      );
      _check(lease, ids);
      if (_selection() != selection) TavernProtocol.fail(TavernError.stale);
      return TavernProtocol.object({'text': result});
    } on ResourceCatalogException {
      TavernProtocol.fail(TavernError.unavailable);
    } on RegexFailure catch (failure) {
      TavernProtocol.fail(switch (failure.kind) {
        RegexFailureKind.invalid => TavernError.invalid,
        RegexFailureKind.timeout => TavernError.unavailable,
        RegexFailureKind.tooLarge => TavernError.limit,
      });
    }
  }

  void _check(TavernWriteLease lease, [List<String>? expectedIds]) {
    lease.check();
    if (!_isCurrent()) TavernProtocol.fail(TavernError.unavailable);
    if (expectedIds != null) {
      final current = _ruleIds();
      if (expectedIds.length != current.length ||
          Iterable<int>.generate(current.length)
              .any((index) => expectedIds[index] != current[index])) {
        TavernProtocol.fail(TavernError.stale);
      }
    }
  }
}

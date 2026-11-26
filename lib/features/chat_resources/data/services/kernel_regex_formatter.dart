// 将显式正则格式化请求限制在当前会话绑定规则内，复用有界异步执行器并检查撤销租约。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_host_bridge.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/regex_matcher.dart';
import '../../domain/services/regex_rewriter.dart';

/// The host owns the session identity and permission check. These callbacks
/// must refer to that captured session, not silently follow another session.
final class KernelRegexFormatter {
  KernelRegexFormatter({
    required ResourceCatalogRepository resources,
    required RegexMatcher matcher,
    required List<String> Function() ruleIds,
    required MacroContext Function() macros,
    required bool Function() isCurrent,
  }) : _resources = resources,
       _rewriter = RegexRewriter(
         matcher,
         order: RegexExecutionOrder.globalPresetScoped,
       ),
       _ruleIds = ruleIds,
       _macros = macros,
       _isCurrent = isCurrent;

  static const method = 'regex.format';

  final ResourceCatalogRepository _resources;
  final RegexRewriter _rewriter;
  final List<String> Function() _ruleIds;
  final MacroContext Function() _macros;
  final bool Function() _isCurrent;

  /// Internal asynchronous transport for the public formatter's arguments.
  /// It is not a synchronous JS bridge and must not be advertised as one.
  Future<Map<String, Object?>> dispatch(
    String name,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  }) async {
    _check(lease);
    if (name != method) KernelProtocol.fail(KernelError.unavailable);
    final input = KernelProtocol.object(params);
    KernelProtocol.keys(input, {
      'text',
      'source',
      'destination',
      if (input.containsKey('options')) 'options',
    });
    final text = input['text'];
    if (text is! String) KernelProtocol.fail(KernelError.invalid);
    final source = switch (input['source']) {
      'user_input' => RegexPlacement.userInput,
      'ai_output' => RegexPlacement.aiOutput,
      'slash_command' => RegexPlacement.slashCommand,
      'world_info' => RegexPlacement.worldInfo,
      'reasoning' => RegexPlacement.reasoning,
      _ => KernelProtocol.fail(KernelError.invalid),
    };
    final destination = switch (input['destination']) {
      'display' => RegexDestination.display,
      'prompt' => RegexDestination.prompt,
      _ => KernelProtocol.fail(KernelError.invalid),
    };
    final options = input.containsKey('options')
        ? KernelProtocol.object(input['options'])
        : const <String, Object?>{};
    KernelProtocol.keys(options, {
      if (options.containsKey('depth')) 'depth',
      if (options.containsKey('character_name')) 'character_name',
    });
    final depth = options['depth'];
    if (options.containsKey('depth') && (depth is! num || !depth.isFinite)) {
      KernelProtocol.fail(KernelError.invalid);
    }
    final characterName = options['character_name'];
    if (options.containsKey('character_name') && characterName is! String) {
      KernelProtocol.fail(KernelError.invalid);
    }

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
        final catalog = await _resources.read();
        _check(lease, ids);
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
      return KernelProtocol.object({'text': result});
    } on ResourceCatalogException {
      KernelProtocol.fail(KernelError.unavailable);
    } on RegexFailure catch (failure) {
      KernelProtocol.fail(switch (failure.kind) {
        RegexFailureKind.invalid => KernelError.invalid,
        RegexFailureKind.timeout => KernelError.unavailable,
        RegexFailureKind.tooLarge => KernelError.limit,
      });
    }
  }

  void _check(KernelWriteLease lease, [List<String>? expectedIds]) {
    lease.check();
    if (!_isCurrent()) KernelProtocol.fail(KernelError.unavailable);
    if (expectedIds != null) {
      final current = _ruleIds();
      if (expectedIds.length != current.length ||
          Iterable<int>.generate(current.length).any(
            (index) => expectedIds[index] != current[index],
          )) {
        KernelProtocol.fail(KernelError.stale);
      }
    }
  }
}

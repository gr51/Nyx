// 复用既有宏解析器提供固定只读宏和 slash 子集，不调度写入或外部执行。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_macro_resolver.dart';
import 'package:nyx/features/stories/domain/variables/variable_store.dart';

import 'kernel_host_bridge.dart';
import 'kernel_protocol.dart';
import 'kernel_resource_service.dart';

final class KernelReadonlyService {
  KernelReadonlyService({
    required this.resources,
    this.variables,
    this.variableSnapshot,
    this.messages,
    this.messageId,
    this.messageAddress,
  });

  final KernelResourceService resources;
  final VariableStore? Function(String chatId)? variables;
  final VariableSnapshot? Function(String chatId)? variableSnapshot;
  /// Host-approved TH messages in floor order: {message_id, role, message}.
  /// Missing input means unavailable, never a fabricated turn-to-floor map.
  final List<Map<String, Object?>> Function()? messages;
  final int? messageId;
  final VariableAddress? Function()? messageAddress;

  // This identifies our subset, not an installed upstream helper release.
  static const helperVersion = '0.1.0-nyx-readonly';
  static const methodFeatures = {
    'macro.substitute': 'macros.read.v1',
    'slash.trigger': 'slash.read.v1',
    'helper.version': 'helper.version.v1',
  };
  static const slashCommands = {'pass', 'return', 'getvar', 'getchatvar', 'getglobalvar'};

  Future<Map<String, Object?>> dispatch(
    String method,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  }) async {
    try {
      final session = resources.checkedSession(lease);
      if (method == 'helper.version') {
        KernelProtocol.keys(params, const {});
        return {'version': helperVersion};
      }
      if (!methodFeatures.containsKey(method)) { KernelProtocol.fail(KernelError.unavailable); }
      KernelProtocol.keys(params, {method == 'macro.substitute' ? 'text' : 'command'});
      final input = params[method == 'macro.substitute' ? 'text' : 'command'];
      if (input is! String) { KernelProtocol.fail(KernelError.invalid); }
      KernelProtocol.copyJson(input);
      final command = method == 'slash.trigger' ? _parseSlash(input) : null;
      final snapshot = await resources.snapshot(lease: lease);
      resources.checkUnchanged(session, lease);
      final values = (snapshot['macros'] as Map).cast<String, String>();
      final context = MacroContext(
        charName: values['char']!, userName: values['user']!,
        stableSeed: session.id, values: values,
      );
      final snapshotVariables = variableSnapshot?.call(session.id);
      final store = snapshotVariables == null ? variables?.call(session.id) : null;
      final reader = _ReadOnlyVariables(
        snapshotVariables != null
            ? VariableMacroResolver.readOnly(
                snapshot: snapshotVariables,
                chatId: session.id,
                characterId: session.character.id,
                message: messageAddress?.call(),
              )
            : store == null || store.needsReset
            ? null
            : VariableMacroResolver(
                store: store,
                chatId: session.id,
                characterId: session.character.id,
                message: messageAddress?.call(),
              ),
      );
      String substitute(String text) => substituteMacros(
        text, context: context, variables: reader,
        messages: messages?.call(), messageId: messageId,
      );
      final String result;
      if (command == null) {
        result = substitute(input);
      } else if (command.name == 'pass' || command.name == 'return') {
        result = substitute(command.argument);
      } else {
        final key = substitute(command.argument).trim();
        if (key.isEmpty) { KernelProtocol.fail(KernelError.invalid); }
        result = reader.resolve(command.name == 'getglobalvar' ? 'getglobalvar' : 'getvar', [key])!;
      }
      resources.checkUnchanged(session, lease);
      return KernelProtocol.object({(method == 'macro.substitute' ? 'text' : 'result'): result});
    } on KernelFailure {
      rethrow;
    } catch (_) {
      KernelProtocol.fail(KernelError.unavailable);
    }
  }

  /// Host-side full existing text macro engine, but variable writes are always
  /// denied. Only an explicit host floor projection enables floor macros.
  static String substituteMacros(
    String text, {
    required MacroContext context,
    MacroVariableResolver? variables,
    List<Map<String, Object?>>? messages,
    int? messageId,
  }) {
    final reader = _ReadOnlyVariables(variables);
    final messageValues = <String, String>{};
    if (messages != null) {
      String last(String? role) {
        for (final message in messages.reversed) {
          if (role == null || message['role'] == role) {
            final value = message['message'];
            if (value is! String) { KernelProtocol.fail(KernelError.unavailable); }
            return value;
          }
        }
        return '';
      }
      messageValues.addAll({
        MacroValue.lastMessage: last(null),
        MacroValue.lastUserMessage: last('user'),
        MacroValue.lastCharMessage: last('assistant'),
      });
    } else if (RegExp(r'\{\{\s*last(?:user|char)?message\s*\}\}', caseSensitive: false).hasMatch(text)) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    final expanded = expandMacros(text, context.withValues(messageValues), variables: reader);
    return expanded.replaceAllMapped(_floorMacro, (match) {
      final name = match[1]!.toLowerCase();
      if (name == 'messageid') {
        if (messageId == null) { KernelProtocol.fail(KernelError.unavailable); }
        return '$messageId';
      }
      if (messages == null) { KernelProtocol.fail(KernelError.unavailable); }
      if (messages.isEmpty) { return '-1'; }
      final id = messages.last['message_id'];
      if (id is! int || id < 0) { KernelProtocol.fail(KernelError.unavailable); }
      return '$id';
    });
  }

  static final _floorMacro = RegExp(r'\{\{\s*(lastMessageId|messageId)\s*\}\}', caseSensitive: false);

  /// Deliberately one command: no pipes, closures, named options, escaping
  /// language or arbitrary dispatch. Macro output is never reparsed as code.
  static ({String name, String argument}) _parseSlash(String input) {
    final text = input.trim();
    if (text.contains('|') || text.contains('\n') || text.contains('\r') ||
        text.contains('{:') || text.contains(':}')) {
      KernelProtocol.fail(KernelError.denied);
    }
    final match = RegExp(r'^/([a-z]+)(?:\s+([\s\S]*))?$').firstMatch(text);
    if (match == null) { KernelProtocol.fail(KernelError.invalid); }
    final name = match[1]!;
    if (!slashCommands.contains(name)) { KernelProtocol.fail(KernelError.denied); }
    var argument = match[2] ?? '';
    if (RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=').hasMatch(argument)) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    if (argument.startsWith('"') || argument.startsWith("'")) {
      final quote = argument[0];
      if (argument.length < 2 || !argument.endsWith(quote) || argument.contains('\\')) {
        KernelProtocol.fail(KernelError.invalid);
      }
      argument = argument.substring(1, argument.length - 1);
      if (argument.contains(quote)) { KernelProtocol.fail(KernelError.invalid); }
    }
    return (name: name, argument: argument);
  }
}

final class _ReadOnlyVariables implements MacroVariableResolver {
  const _ReadOnlyVariables(this.reader);
  final MacroVariableResolver? reader;

  @override
  String? resolve(String name, List<String> arguments) {
    if (!readOnlyVariableMacroArguments.containsKey(name)) {
      KernelProtocol.fail(KernelError.denied);
    }
    if (reader == null) { KernelProtocol.fail(KernelError.unavailable); }
    final value = reader!.resolve(name, arguments);
    if (value == null) { KernelProtocol.fail(KernelError.unavailable); }
    return value;
  }
}

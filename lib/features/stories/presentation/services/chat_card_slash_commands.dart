// 解析有限的角色卡 Slash 命令，并通过原生租约执行会话变量与获批动作。
import 'dart:async';

import '../../../../core/platform/compatibility/compatibility_script_lease.dart';

typedef ChatCardSlashVariables = ({int revision, Map<String, Object?> values});

typedef ChatCardSlashRead = FutureOr<ChatCardSlashVariables> Function(
  CompatibilityScriptLease lease,
);

typedef ChatCardSlashWrite = FutureOr<int> Function(
  CompatibilityScriptLease lease,
  int expectedRevision,
  Map<String, Object?> variables,
);

sealed class ChatCardSlashEffect {
  const ChatCardSlashEffect(this.expectedRevision);

  final int expectedRevision;
}

final class ChatCardSlashSend extends ChatCardSlashEffect {
  const ChatCardSlashSend(super.expectedRevision, this.text);

  final String text;
}

final class ChatCardSlashTrigger extends ChatCardSlashEffect {
  const ChatCardSlashTrigger(super.expectedRevision);
}

typedef ChatCardSlashConfirm = FutureOr<bool> Function(
  CompatibilityScriptLease lease,
  ChatCardSlashEffect effect,
);

typedef ChatCardSlashSendMessage = FutureOr<bool> Function(
  CompatibilityScriptLease lease,
  ChatCardSlashSend effect,
);

typedef ChatCardSlashRunTrigger = FutureOr<String> Function(
  CompatibilityScriptLease lease,
  ChatCardSlashTrigger effect,
);

enum ChatCardSlashError {
  invalidSyntax,
  unsupportedCommand,
  unsupportedArguments,
  nonAtomic,
  unavailable,
  denied,
  revoked,
  invalidValue,
  limit,
  saveFailed,
}

final class ChatCardSlashException implements Exception {
  const ChatCardSlashException(this.code);

  final ChatCardSlashError code;

  @override
  String toString() => 'ChatCardSlashException(${code.name})';
}

/// Executes one request carrying a native document lease. The exact supported
/// forms are `/getvar key`, `/setvar key=key text`, `/addvar key=key number`,
/// `/send text`, and `/trigger` with no arguments. Keys are flat chat keys.
///
/// An unescaped pipe outside double quotes separates steps. Text is either one
/// double quoted argument or unquoted text (internal spaces are retained).
/// Only `\"`, `\|`, and `\\` are escapes. A bare or quoted `{{pipe}}`, or
/// omitted text after a pipe, consumes the prior string as opaque data.
/// Other macros, closures and command options are outside this grammar.
/// Missing reads yield an empty pipe; adds use decimal arithmetic and start a
/// missing variable at zero. Set returns its assigned text, add returns the
/// sum, send returns an empty pipe, and trigger returns the real owner result.
///
/// [readChatVariables] must supply the revision and persisted chat table from
/// the same authorized session snapshot. [writeChatVariables] must use the
/// guarded chat vars owner, succeed only after durable publication, and return
/// the committed revision. Variable-only pipelines commit at most once.
///
/// [confirmEffect] must ask in trusted UI for this exact immutable proposal.
/// [sendMessage] must append the exact text as data, without starting
/// generation, and return true only after it is saved. [runTrigger] must go
/// through the real generation owner with UI authorization and return its
/// result. Both must check the
/// proposed revision, session authorization and lease at their actual commit
/// boundaries, and listen to [CompatibilityScriptLease.ended] when work can
/// remain pending. The executor cannot cancel work that ignores its lease.
final class ChatCardSlashCommands {
  const ChatCardSlashCommands({
    required this.isAuthorized,
    required this.readChatVariables,
    required this.writeChatVariables,
    this.confirmEffect,
    this.sendMessage,
    this.runTrigger,
  });

  final bool Function() isAuthorized;
  final ChatCardSlashRead readChatVariables;
  final ChatCardSlashWrite writeChatVariables;
  final ChatCardSlashConfirm? confirmEffect;
  final ChatCardSlashSendMessage? sendMessage;
  final ChatCardSlashRunTrigger? runTrigger;

  Future<String> execute(
    String source, {
    required CompatibilityScriptLease lease,
  }) async {
    _check(lease);
    final steps = _parse(source);
    final last = steps.last.command;
    if (last.isEffect &&
        (confirmEffect == null ||
            (last == _Command.send
                ? sendMessage == null
                : runTrigger == null))) {
      _fail(ChatCardSlashError.unavailable);
    }

    final snapshot = await _whileCurrent(lease, () => readChatVariables(lease));
    if (snapshot.revision < 0) _fail(ChatCardSlashError.invalidValue);
    // Keep untouched entries in the owner snapshot. Stage only the keys this
    // pipeline touches, so a read or an invalid pipeline cannot mutate it.
    final staged = <String, Object?>{};
    Object? lookup(String key) =>
        staged.containsKey(key) ? staged[key] : snapshot.values[key];
    var pipe = '';
    for (final step in steps) {
      _check(lease);
      final text = step.text ?? pipe;
      switch (step.command) {
        case _Command.get:
          pipe = _scalarText(lookup(step.key!));
        case _Command.set:
          staged[step.key!] = pipe = text;
        case _Command.add:
          final key = step.key!;
          final current = lookup(key);
          final initial = current == null ? 0 : _decimal(_scalarText(current));
          final sum = _boundedNumber(initial + _decimal(text));
          staged[key] = sum;
          pipe = sum.toString();
        case _Command.send:
          if (text.trim().isEmpty) _fail(ChatCardSlashError.invalidValue);
          final effect = ChatCardSlashSend(snapshot.revision, text);
          await _confirm(lease, effect);
          if (!await _whileCurrent(lease, () => sendMessage!(lease, effect))) {
            _fail(ChatCardSlashError.saveFailed);
          }
          _check(lease);
          return '';
        case _Command.trigger:
          final effect = ChatCardSlashTrigger(snapshot.revision);
          await _confirm(lease, effect);
          final result = await _whileCurrent(
            lease,
            () => runTrigger!(lease, effect),
          );
          _check(lease);
          return result;
      }
    }
    if (staged.isNotEmpty) {
      final values = Map<String, Object?>.unmodifiable({
        ...snapshot.values,
        ...staged,
      });
      final revision = await _whileCurrent(
        lease,
        () => writeChatVariables(lease, snapshot.revision, values),
      );
      if (revision <= snapshot.revision) _fail(ChatCardSlashError.saveFailed);
    }
    _check(lease);
    return pipe;
  }

  Future<void> _confirm(
    CompatibilityScriptLease lease,
    ChatCardSlashEffect effect,
  ) async {
    final approved = await _whileCurrent(
      lease,
      () => confirmEffect!(lease, effect),
    );
    if (!approved) _fail(ChatCardSlashError.denied);
  }

  void _check(CompatibilityScriptLease lease) {
    if (!lease.isCurrent()) _fail(ChatCardSlashError.revoked);
    if (!isAuthorized()) _fail(ChatCardSlashError.unavailable);
    // The authorization predicate must not be able to leave a stale request
    // passing this check if it invalidates the native lease synchronously.
    if (!lease.isCurrent()) _fail(ChatCardSlashError.revoked);
  }

  Future<T> _whileCurrent<T>(
    CompatibilityScriptLease lease,
    FutureOr<T> Function() work,
  ) async {
    _check(lease);
    try {
      return await work();
    } finally {
      _check(lease);
    }
  }
}

enum _Command {
  get,
  set,
  add,
  send,
  trigger;

  bool get isEffect => this == send || this == trigger;
  bool get writes => this == set || this == add;
}

typedef _Step = ({_Command command, String? key, String? text});

const _maxSource = 8192;
const _maxSteps = 16;
const _maxKey = 64;
const _maxNumber = 9007199254740991;
const _pipe = '{{pipe}}';
final _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');
final _head = RegExp(r'^/([a-z]+)(?=[ \t\r\n]|$)');
final _namedKey = RegExp(
  r'^key=(?:"([^"\\]*)"|([^ \t\r\n"\\]+))(?=[ \t\r\n]|$)',
);
final _key = RegExp(r'^[\p{L}\p{M}\p{N}_-]+$', unicode: true);
final _option = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_.-]*=');
final _nestedCommand = RegExp(r'(?:^|[ \t\r\n])/[a-zA-Z/]');
final _number = RegExp(
  r'^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$',
);

List<_Step> _parse(String source) {
  if (source.length > _maxSource) _fail(ChatCardSlashError.limit);
  if (_controls.hasMatch(source)) _fail(ChatCardSlashError.invalidSyntax);
  final steps = <_Step>[];
  var writes = false;
  var effect = false;
  for (final segment in _splitPipeline(source)) {
    final step = _parseStep(segment, hasPipe: steps.isNotEmpty);
    if (effect || (step.command.isEffect && writes)) {
      _fail(ChatCardSlashError.nonAtomic);
    }
    writes |= step.command.writes;
    effect = step.command.isEffect;
    steps.add(step);
  }
  return steps;
}

List<String> _splitPipeline(String source) {
  final segments = <String>[];
  var start = 0;
  var quoted = false;
  for (var i = 0; i < source.length; i++) {
    switch (source[i]) {
      case r'\':
        if (++i == source.length || !_isEscape(source[i])) {
          _fail(ChatCardSlashError.invalidSyntax);
        }
      case '"':
        quoted = !quoted;
      case '|' when !quoted:
        if (segments.length >= _maxSteps - 1) _fail(ChatCardSlashError.limit);
        segments.add(source.substring(start, i).trim());
        start = i + 1;
    }
  }
  if (quoted) _fail(ChatCardSlashError.invalidSyntax);
  segments.add(source.substring(start).trim());
  return segments;
}

bool _isEscape(String char) => char == r'\' || char == '"' || char == '|';

_Step _parseStep(String segment, {required bool hasPipe}) {
  if (segment.isEmpty) _fail(ChatCardSlashError.invalidSyntax);
  final head = _head.firstMatch(segment);
  if (head == null) _fail(ChatCardSlashError.unsupportedCommand);
  final command = switch (head[1]) {
    'getvar' => _Command.get,
    'setvar' => _Command.set,
    'addvar' => _Command.add,
    'send' => _Command.send,
    'trigger' => _Command.trigger,
    _ => _fail(ChatCardSlashError.unsupportedCommand),
  };
  var arguments = segment.substring(head.end).trim();
  String? key;
  if (command == _Command.get) {
    key = _parseKey(
      arguments.length >= 2 &&
              arguments.startsWith('"') &&
              arguments.endsWith('"')
          ? arguments.substring(1, arguments.length - 1)
          : arguments,
    );
    return (command: command, key: key, text: null);
  }
  if (command == _Command.trigger) {
    if (arguments.isNotEmpty) _fail(ChatCardSlashError.unsupportedArguments);
    return (command: command, key: null, text: null);
  }
  if (command.writes) {
    final named = _namedKey.firstMatch(arguments);
    if (named == null) _fail(ChatCardSlashError.unsupportedArguments);
    key = _parseKey((named[1] ?? named[2])!);
    arguments = arguments.substring(named.end).trim();
  }
  final text = arguments.isEmpty ? null : _textArgument(arguments);
  if (text == null || text == _pipe) {
    if (!hasPipe) _fail(ChatCardSlashError.unsupportedArguments);
    return (command: command, key: key, text: null);
  }
  if (command == _Command.add) _decimal(text);
  if (command == _Command.send && text.trim().isEmpty) {
    _fail(ChatCardSlashError.invalidValue);
  }
  return (command: command, key: key, text: text);
}

String _parseKey(String key) {
  if (key.isEmpty ||
      key.length > _maxKey ||
      _key.firstMatch(key)?.end != key.length ||
      const {'__proto__', 'constructor', 'prototype'}.contains(key)) {
    _fail(ChatCardSlashError.unsupportedArguments);
  }
  return key;
}

String _textArgument(String raw) {
  final quoted = raw.startsWith('"');
  if (!quoted && (_option.hasMatch(raw) || _nestedCommand.hasMatch(raw))) {
    _fail(ChatCardSlashError.unsupportedArguments);
  }
  final value = StringBuffer();
  for (var i = quoted ? 1 : 0; i < raw.length; i++) {
    final char = raw[i];
    if (char == '"') {
      if (!quoted || i != raw.length - 1) {
        _fail(ChatCardSlashError.invalidSyntax);
      }
    } else {
      // _splitPipeline already validated every raw escape.
      value.write(char == r'\' ? raw[++i] : char);
    }
  }
  final text = value.toString();
  if (text != _pipe &&
      const ['{{', '}}', '{:', ':}', r'${', r'$('].any(text.contains)) {
    _fail(ChatCardSlashError.unsupportedArguments);
  }
  return text;
}

String _scalarText(Object? value) {
  final text = switch (value) {
    null => '',
    String() => value,
    bool() => value.toString(),
    num() => _boundedNumber(value).toString(),
    _ => _fail(ChatCardSlashError.invalidValue),
  };
  if (text.length > _maxSource) _fail(ChatCardSlashError.limit);
  if (_controls.hasMatch(text)) _fail(ChatCardSlashError.invalidValue);
  return text;
}

num _decimal(String text) {
  if (text.length > 64 || _number.firstMatch(text)?.end != text.length) {
    _fail(ChatCardSlashError.invalidValue);
  }
  return _boundedNumber(num.tryParse(text));
}

num _boundedNumber(num? value) {
  if (value == null ||
      !value.isFinite ||
      value < -_maxNumber ||
      value > _maxNumber) {
    _fail(ChatCardSlashError.invalidValue);
  }
  return value;
}

Never _fail(ChatCardSlashError code) => throw ChatCardSlashException(code);

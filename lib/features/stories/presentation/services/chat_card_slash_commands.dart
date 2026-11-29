// 解析有限的角色卡 Slash 命令，并通过原生租约执行会话变量、结构消息与获批动作。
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

/// Reads one injected variable scope. Only `global` is exposed to this grammar.
/// The chat scope is served by [ChatCardSlashRead] so a pipeline stages it in
/// one commit.
typedef ChatCardSlashScopeRead = FutureOr<Map<String, Object?>> Function(
  CompatibilityScriptLease lease,
  String scope,
);

/// Replaces one injected variable scope. [expectedRevision] is the authorized
/// session snapshot the command was parsed against; the owner must persist
/// durably, validate its own scope at the commit boundary and return the
/// committed revision, or null when it refused.
typedef ChatCardSlashScopeWrite = FutureOr<int?> Function(
  CompatibilityScriptLease lease,
  int expectedRevision,
  String scope,
  Map<String, Object?> values,
);

/// Persists the current session. Returns the durable revision, or null when the
/// save failed or the expected revision no longer matches.
typedef ChatCardSlashFlush = FutureOr<int?> Function(
  CompatibilityScriptLease lease,
  int expectedRevision,
);

enum ChatCardSlashSpeaker { system, character }

/// Appends one structural message through the owner's revision-checked stream
/// commit. Returns the committed chat revision, or null when refused.
typedef ChatCardSlashAppend = FutureOr<int?> Function(
  CompatibilityScriptLease lease,
  int expectedRevision,
  ChatCardSlashSpeaker speaker,
  String text,
);

/// Deletes one structural message. A null [index] means the last message.
typedef ChatCardSlashDelete = FutureOr<int?> Function(
  CompatibilityScriptLease lease,
  int expectedRevision,
  int? index,
);

enum ChatCardSlashGeneration { continueLast, regenerate, stop }

/// Hands the request to the real generation owner. Returns true only when the
/// owner accepted it; the executor never waits for or fabricates reply text.
typedef ChatCardSlashGenerate = FutureOr<bool> Function(
  CompatibilityScriptLease lease,
  ChatCardSlashGeneration kind,
);

sealed class ChatCardSlashEffect {
  const ChatCardSlashEffect(this.expectedRevision);

  final int expectedRevision;
}

final class ChatCardSlashSend extends ChatCardSlashEffect {
  const ChatCardSlashSend(super.expectedRevision, this.text);

  final String text;
}

/// A confirmed send-and-trigger intent committed by one generation owner.
final class ChatCardSlashSendAndTrigger extends ChatCardSlashEffect {
  const ChatCardSlashSendAndTrigger(super.expectedRevision, this.text);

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

typedef ChatCardSlashSendAndTriggerRunner = FutureOr<bool> Function(
  CompatibilityScriptLease lease,
  ChatCardSlashSendAndTrigger effect,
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

/// Executes one request carrying a native document lease. The closed command
/// set is:
///
/// * chat variables: `/getvar key`, `/setvar key=key text`,
///   `/addvar key=key number`, plus the `/getchavar` and `/setchavar` aliases.
/// * shared scope: `/getglobalvar key` and `/setglobalvar key=key text`.
/// * messages: `/send text` (real send owner, appends the user turn and starts
///   generation), an adjacent `/send text | /trigger` pair (one atomic send and
///   generation attempt), `/sys text` and `/sendas text` (structural append
///   without generation), `/del [index]` (last message by default).
/// * generation: `/continue`, `/regenerate`, `/stop`.
/// * durable state: `/flush`.
/// * terminal value commands: `/pass [text]`, `/echo [text]`, `/comment [text]`
///   and `/trigger` with no arguments.
///
/// Keys are flat chat keys. An unescaped pipe outside double quotes separates
/// steps. Text is either one double quoted argument or unquoted text (internal
/// spaces are retained). Only `\"`, `\|`, and `\\` are escapes. A bare or
/// quoted `{{pipe}}`, or omitted text after a pipe, consumes the prior string
/// as opaque data. Other macros, closures and command options are outside this
/// grammar.
///
/// Missing reads yield an empty pipe; adds use decimal arithmetic and start a
/// missing variable at zero. Set returns its assigned text, add returns the
/// sum, send returns an empty pipe, and trigger returns the real owner result.
/// `/flush` returns the current pipe after committing staged variables.
/// Append, delete, generation and flush commands end the pipeline.
///
/// [readChatVariables] must supply the revision and persisted chat table from
/// the same authorized session snapshot. [writeChatVariables] must use the
/// guarded chat vars owner, succeed only after durable publication, and return
/// the committed revision. Variable-only pipelines commit at most once.
///
/// [confirmEffect] must ask in trusted UI for this exact immutable proposal.
/// [sendMessage] must hand the exact text to the real send owner, which appends
/// the user turn and starts generation with that owner's normal semantics, and
/// must return true only when the owner accepted it. [runTrigger] must go
/// through the real generation owner (continue the last reply, otherwise send
/// the current draft) and return its result. [appendMessage], [deleteMessage]
/// and [flushSession] must use the structural and persistence owners described
/// on their typedefs. All of them must check the proposed revision, session
/// authorization and lease at their actual commit boundaries, and listen to
/// [CompatibilityScriptLease.ended] when work can remain pending. The executor
/// cannot cancel work that ignores its lease.
final class ChatCardSlashCommands {
  const ChatCardSlashCommands({
    required this.isAuthorized,
    required this.readChatVariables,
    required this.writeChatVariables,
    this.readScopedVariables,
    this.writeScopedVariables,
    this.flushSession,
    this.appendMessage,
    this.deleteMessage,
    this.generate,
    this.confirmEffect,
    this.sendMessage,
    this.runTrigger,
    this.sendAndTrigger,
  });

  final bool Function() isAuthorized;
  final ChatCardSlashRead readChatVariables;
  final ChatCardSlashWrite writeChatVariables;
  final ChatCardSlashScopeRead? readScopedVariables;
  final ChatCardSlashScopeWrite? writeScopedVariables;
  final ChatCardSlashFlush? flushSession;
  final ChatCardSlashAppend? appendMessage;
  final ChatCardSlashDelete? deleteMessage;
  final ChatCardSlashGenerate? generate;
  final ChatCardSlashConfirm? confirmEffect;
  final ChatCardSlashSendMessage? sendMessage;
  final ChatCardSlashRunTrigger? runTrigger;
  final ChatCardSlashSendAndTriggerRunner? sendAndTrigger;

  Future<String> execute(
    String source, {
    required CompatibilityScriptLease lease,
  }) async {
    _check(lease);
    final steps = _parse(source);
    for (final step in steps) {
      if (!_available(step.command)) _fail(ChatCardSlashError.unavailable);
    }

    final snapshot = await _whileCurrent(lease, () => readChatVariables(lease));
    if (snapshot.revision < 0) _fail(ChatCardSlashError.invalidValue);
    var currentRevision = snapshot.revision;
    // Keep untouched entries in the owner snapshot. Stage only the keys this
    // pipeline touches, so a read or an invalid pipeline cannot mutate it.
    final staged = <String, Object?>{};
    Object? lookup(String key) =>
        staged.containsKey(key) ? staged[key] : snapshot.values[key];
    var pipe = '';
    String? result;
    var flush = false;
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
        case _Command.getGlobal:
          pipe = await _readGlobal(lease, step.key!);
        case _Command.setGlobal:
          pipe = await _writeGlobal(lease, snapshot.revision, step.key!, text);
        case _Command.pass:
        case _Command.echo:
          // Terminal value commands still commit a preceding variable write.
          result = text;
          break;
        case _Command.comment:
          result = pipe;
          break;
        case _Command.flush:
          // Committed below, after every staged chat variable write.
          flush = true;
          break;
        case _Command.send:
          if (text.trim().isEmpty) _fail(ChatCardSlashError.invalidValue);
          if (staged.isNotEmpty) _fail(ChatCardSlashError.nonAtomic);
          final effect = ChatCardSlashSend(snapshot.revision, text);
          await _confirm(lease, effect);
          if (!await _whileCurrent(lease, () => sendMessage!(lease, effect))) {
            _fail(ChatCardSlashError.saveFailed);
          }
          _check(lease);
          return '';
        case _Command.sendAndTrigger:
          if (text.trim().isEmpty) _fail(ChatCardSlashError.invalidValue);
          if (staged.isNotEmpty) {
            final committed = await _whileCurrent(
              lease,
              () => writeChatVariables(
                lease,
                currentRevision,
                Map<String, Object?>.unmodifiable({
                  ...snapshot.values,
                  ...staged,
                }),
              ),
            );
            if (committed <= currentRevision) {
              _fail(ChatCardSlashError.saveFailed);
            }
            currentRevision = committed;
            staged.clear();
          }
          final effect = ChatCardSlashSendAndTrigger(currentRevision, text);
          await _confirm(lease, effect);
          if (!await _whileCurrent(
            lease,
            () => sendAndTrigger!(lease, effect),
          )) {
            _fail(ChatCardSlashError.saveFailed);
          }
          _check(lease);
          return '';
        case _Command.sys:
          if (staged.isNotEmpty) _fail(ChatCardSlashError.nonAtomic);
        case _Command.sendas:
          if (staged.isNotEmpty) _fail(ChatCardSlashError.nonAtomic);
          if (text.trim().isEmpty) _fail(ChatCardSlashError.invalidValue);
          final revision = await _whileCurrent(
            lease,
            () => appendMessage!(
              lease,
              snapshot.revision,
              step.command == _Command.sys
                  ? ChatCardSlashSpeaker.system
                  : ChatCardSlashSpeaker.character,
              text,
            ),
          );
          if (revision == null) _fail(ChatCardSlashError.saveFailed);
          _check(lease);
          return '';
        case _Command.del:
          if (staged.isNotEmpty) _fail(ChatCardSlashError.nonAtomic);
          final revision = await _whileCurrent(
            lease,
            () => deleteMessage!(lease, snapshot.revision, step.index),
          );
          if (revision == null) _fail(ChatCardSlashError.saveFailed);
          _check(lease);
          return '';
        case _Command.continueReply:
        case _Command.regenerate:
        case _Command.stop:
          if (staged.isNotEmpty) _fail(ChatCardSlashError.nonAtomic);
          final accepted = await _whileCurrent(
            lease,
            () => generate!(
              lease,
              switch (step.command) {
                _Command.continueReply => ChatCardSlashGeneration.continueLast,
                _Command.regenerate => ChatCardSlashGeneration.regenerate,
                _ => ChatCardSlashGeneration.stop,
              },
            ),
          );
          if (!accepted) _fail(ChatCardSlashError.unavailable);
          _check(lease);
          return '';
        case _Command.trigger:
          if (staged.isNotEmpty) _fail(ChatCardSlashError.nonAtomic);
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
    var revision = snapshot.revision;
    if (staged.isNotEmpty) {
      final values = Map<String, Object?>.unmodifiable({
        ...snapshot.values,
        ...staged,
      });
      final committed = await _whileCurrent(
        lease,
        () => writeChatVariables(lease, revision, values),
      );
      if (committed <= revision) _fail(ChatCardSlashError.saveFailed);
      revision = committed;
      currentRevision = committed;
    }
    if (flush) {
      final flushed = await _whileCurrent(
        lease,
        () => flushSession!(lease, revision),
      );
      if (flushed == null) _fail(ChatCardSlashError.saveFailed);
    }
    _check(lease);
    return result ?? pipe;
  }

  bool _available(_Command command) => switch (command) {
    _Command.get ||
    _Command.set ||
    _Command.add ||
    _Command.pass ||
    _Command.echo ||
    _Command.comment => true,
    _Command.send => confirmEffect != null && sendMessage != null,
    _Command.sendAndTrigger => confirmEffect != null && sendAndTrigger != null,
    _Command.trigger => confirmEffect != null && runTrigger != null,
    _Command.getGlobal => readScopedVariables != null,
    _Command.setGlobal =>
      readScopedVariables != null && writeScopedVariables != null,
    _Command.flush => flushSession != null,
    _Command.sys || _Command.sendas => appendMessage != null,
    _Command.del => deleteMessage != null,
    _Command.continueReply ||
    _Command.regenerate ||
    _Command.stop => generate != null,
  };

  /// Reads one key from the injected `global` scope. The whole scope is read
  /// per step so a preceding `/setglobalvar` in the same pipeline is visible.
  Future<String> _readGlobal(
    CompatibilityScriptLease lease,
    String key,
  ) async {
    final values = await _whileCurrent(
      lease,
      () => readScopedVariables!(lease, 'global'),
    );
    return _scalarText(values[key]);
  }

  /// Merges one key into the injected `global` scope through its owner. The
  /// owner decides whether [expectedRevision] still matches the scope it owns.
  Future<String> _writeGlobal(
    CompatibilityScriptLease lease,
    int expectedRevision,
    String key,
    String text,
  ) async {
    final values = await _whileCurrent(
      lease,
      () => readScopedVariables!(lease, 'global'),
    );
    final merged = Map<String, Object?>.unmodifiable({...values, key: text});
    final revision = await _whileCurrent(
      lease,
      () => writeScopedVariables!(lease, expectedRevision, 'global', merged),
    );
    if (revision == null) _fail(ChatCardSlashError.saveFailed);
    return text;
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
  getGlobal,
  setGlobal,
  send,
  sendAndTrigger,
  trigger,
  pass,
  echo,
  comment,
  flush,
  del,
  sys,
  sendas,
  continueReply,
  regenerate,
  stop;

  /// Effect commands hand work to another owner and end the pipeline, so a
  /// preceding staged variable write could never be committed.
  bool get isEffect =>
      this == send ||
      this == sendAndTrigger ||
      this == trigger ||
      this == sys ||
      this == sendas ||
      this == del ||
      this == continueReply ||
      this == regenerate ||
      this == stop;
  bool get isTerminal =>
      isEffect ||
      this == pass ||
      this == echo ||
      this == comment ||
      this == flush;
  bool get writes => this == set || this == add || this == setGlobal;
}

typedef _Step = ({_Command command, String? key, String? text, int? index});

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

/// Bounded, leading-zero-free message index. Deeper validation belongs to the
/// structural owner, which knows the live stream length.
final _index = RegExp(r'^(?:0|[1-9][0-9]{0,8})$');

List<_Step> _parse(String source) {
  if (source.length > _maxSource) _fail(ChatCardSlashError.limit);
  if (_controls.hasMatch(source)) _fail(ChatCardSlashError.invalidSyntax);
  final steps = <_Step>[];
  var writes = false;
  var terminal = false;
  final segments = _splitPipeline(source);
  for (var index = 0; index < segments.length; index++) {
    final step = _parseStep(segments[index], hasPipe: index > 0);
    final sendTriggerPair =
        index > 0 &&
        step.command == _Command.trigger &&
        steps.isNotEmpty &&
        steps.last.command == _Command.send;
    if ((terminal && !sendTriggerPair) ||
        (step.command.isEffect && writes && !sendTriggerPair)) {
      _fail(ChatCardSlashError.nonAtomic);
    }
    writes |= step.command.writes;
    terminal = step.command.isTerminal;
    steps.add(step);
  }
  if (steps.length >= 2 &&
      steps[steps.length - 2].command == _Command.send &&
      steps.last.command == _Command.trigger) {
    final send = steps[steps.length - 2];
    final trigger = steps.last;
    steps
      ..removeLast()
      ..removeLast()
      ..add((
        command: _Command.sendAndTrigger,
        key: null,
        text: send.text,
        index: null,
      ));
    if (trigger.key != null || trigger.text != null || trigger.index != null) {
      _fail(ChatCardSlashError.invalidSyntax);
    }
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
    'getvar' || 'getchavar' => _Command.get,
    'setvar' || 'setchavar' => _Command.set,
    'addvar' => _Command.add,
    'getglobalvar' => _Command.getGlobal,
    'setglobalvar' => _Command.setGlobal,
    'send' => _Command.send,
    'sendas' => _Command.sendas,
    'sys' => _Command.sys,
    'del' => _Command.del,
    'flush' => _Command.flush,
    'continue' => _Command.continueReply,
    'regenerate' => _Command.regenerate,
    'stop' => _Command.stop,
    'trigger' => _Command.trigger,
    'pass' => _Command.pass,
    'echo' => _Command.echo,
    'comment' => _Command.comment,
    _ => _fail(ChatCardSlashError.unsupportedCommand),
  };
  var arguments = segment.substring(head.end).trim();
  String? key;
  if (command == _Command.get || command == _Command.getGlobal) {
    key = _parseKey(
      arguments.length >= 2 &&
              arguments.startsWith('"') &&
              arguments.endsWith('"')
          ? arguments.substring(1, arguments.length - 1)
          : arguments,
    );
    return (command: command, key: key, text: null, index: null);
  }
  if (command == _Command.del) {
    if (arguments.isEmpty) {
      return (command: command, key: null, text: null, index: null);
    }
    if (_index.firstMatch(arguments)?.end != arguments.length) {
      _fail(ChatCardSlashError.unsupportedArguments);
    }
    return (
      command: command,
      key: null,
      text: null,
      index: int.parse(arguments),
    );
  }
  if (command == _Command.trigger ||
      command == _Command.flush ||
      command == _Command.continueReply ||
      command == _Command.regenerate ||
      command == _Command.stop) {
    if (arguments.isNotEmpty) _fail(ChatCardSlashError.unsupportedArguments);
    return (command: command, key: null, text: null, index: null);
  }
  if (command == _Command.pass ||
      command == _Command.echo ||
      command == _Command.comment) {
    if (arguments.isEmpty) {
      return (command: command, key: null, text: null, index: null);
    }
    final text = _textArgument(arguments);
    return (
      command: command,
      key: null,
      text: text == _pipe ? null : text,
      index: null,
    );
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
    return (command: command, key: key, text: null, index: null);
  }
  if (command == _Command.add) _decimal(text);
  if ((command == _Command.send ||
          command == _Command.sys ||
          command == _Command.sendas) &&
      text.trim().isEmpty) {
    _fail(ChatCardSlashError.invalidValue);
  }
  return (command: command, key: key, text: text, index: null);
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

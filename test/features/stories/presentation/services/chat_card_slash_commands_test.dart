// 使用假会话验证 Slash 管道的解析、原子保存、确认与撤销边界。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/features/stories/data/services/chat_card_slash_commands.dart';

Matcher _error(ChatCardSlashError code) =>
    isA<ChatCardSlashException>().having((error) => error.code, 'code', code);

Matcher _rejection(String code) => isA<CompatibilityScriptLeaseRejection>()
    .having((error) => error.code, 'code', code);

const CompatibilityScriptIdentity _identity = (
  sessionId: 'fake-session',
  epoch: 0,
  generation: 1,
  frameId: 'fake-frame',
  documentUrl: 'https://example.invalid/fake-document',
  revision: 1,
  requestId: 1,
  requestLeaseId: '000000000000000000000000000000000000000000000001',
  documentLeaseId: '000000000000000000000000000000000000000000000002',
);

Future<Object?> _run(
  ChatCardSlashCommands commands,
  String source, {
  CompatibilityScriptLeaseRegistry? registry,
  Completer<Object?>? worker,
}) {
  final owner = registry ?? CompatibilityScriptLeaseRegistry();
  owner.beginGeneration(_identity.generation);
  return owner.run(
    _identity,
    isCurrent: () => true,
    dispatch: (lease) async {
      // Keep the executor's error available to the test; the native bridge
      // intentionally sanitizes exceptions thrown across its boundary.
      Object? outcome;
      try {
        outcome = await commands.execute(source, lease: lease);
      } catch (error) {
        outcome = error;
      }
      worker?.complete(outcome);
      return outcome;
    },
  );
}

ChatCardSlashCommands _commands({
  bool Function()? isAuthorized,
  ChatCardSlashRead? read,
  ChatCardSlashWrite? write,
  ChatCardSlashConfirm? confirm,
  ChatCardSlashSendMessage? send,
  ChatCardSlashRunTrigger? trigger,
  ChatCardSlashSendAndTriggerRunner? sendAndTrigger,
}) => ChatCardSlashCommands(
  isAuthorized: isAuthorized ?? () => true,
  readChatVariables:
      read ?? (_) => (revision: 7, values: const <String, Object?>{}),
  writeChatVariables:
      write ?? (_, _, _) => fail('unexpected chat variable write'),
  confirmEffect: confirm,
  sendMessage: send,
  runTrigger: trigger,
  sendAndTrigger: sendAndTrigger,
);

void main() {
  test(
    'stages writes in order and publishes one guarded replacement',
    () async {
      final original = <String, Object?>{
        'untouched': const {'nested': 3},
        '计数': '1',
      };
      final writes = <Map<String, Object?>>[];
      final commands = _commands(
        read: (_) => (revision: 32, values: original),
        write: (lease, revision, variables) {
          expect(lease.isCurrent(), isTrue);
          expect(revision, 32);
          expect(variables['untouched'], same(original['untouched']));
          expect(() => variables['extra'] = 1, throwsUnsupportedError);
          writes.add(variables);
          return 33;
        },
      );

      expect(
        await _run(
          commands,
          '/setvar key="计数" "004" | /addvar key=计数 3 | '
          '/setvar key=copy {{pipe}} | /getvar "copy"',
        ),
        '7',
      );
      expect(writes, [
        {
          'untouched': {'nested': 3},
          '计数': 7,
          'copy': '7',
        },
      ]);
      expect(original['计数'], '1');
      expect(original.containsKey('copy'), isFalse);
    },
  );

  test('quoted and escaped pipes are literal and preserve text', () async {
    final writes = <Map<String, Object?>>[];
    final commands = _commands(
      write: (_, revision, values) {
        writes.add(values);
        return revision + 1;
      },
    );

    expect(
      await _run(
        commands,
        r'/setvar key=first "  a | \"b\" \\ c  " | '
        r'/setvar key=second a\|b   c | /getvar first',
      ),
      '  a | "b" \\ c  ',
    );
    expect(writes.single['second'], 'a|b   c');
  });

  test('returns scalar values and an empty pipe for a missing key', () async {
    final commands = _commands(
      read: (_) => (
        revision: 5,
        values: {'number': 12.5, 'flag': false, 'complex': <Object?>[]},
      ),
    );
    expect(await _run(commands, '/getvar absent'), '');
    expect(await _run(commands, '/getvar flag'), 'false');
    expect(await _run(commands, '/getvar number'), '12.5');
    expect(
      await _run(commands, '/getvar complex'),
      _error(ChatCardSlashError.invalidValue),
    );
  });

  test(
    'rejects malformed or unsupported syntax before calling owners',
    () async {
      final commands = _commands(
        read: (_) => fail('syntax must be checked before reading'),
        confirm: (_, _) => fail('syntax must be checked before confirmation'),
      );
      const invalid = [
        ('', ChatCardSlashError.invalidSyntax),
        ('| /getvar x', ChatCardSlashError.invalidSyntax),
        ('/getvar x || /getvar y', ChatCardSlashError.invalidSyntax),
        ('/getvar x |', ChatCardSlashError.invalidSyntax),
        ('/getvar "x', ChatCardSlashError.invalidSyntax),
        ('/setvar key=x "a" "b"', ChatCardSlashError.invalidSyntax),
        (r'/setvar key=x value\q', ChatCardSlashError.invalidSyntax),
        ('/setvar key=x 2 | /eval code', ChatCardSlashError.unsupportedCommand),
        ('/getvar index=0 x', ChatCardSlashError.unsupportedArguments),
        ('/getvar a.b', ChatCardSlashError.unsupportedArguments),
        ('/setvar key=__proto__ a', ChatCardSlashError.unsupportedArguments),
        ('/setvar key=x index=0 a', ChatCardSlashError.unsupportedArguments),
        ('/setvar key=x {{pipe}}', ChatCardSlashError.unsupportedArguments),
        (
          '/setvar key=x {{getvar::y}}',
          ChatCardSlashError.unsupportedArguments,
        ),
        (
          '/setvar key=x value{{pipe}}',
          ChatCardSlashError.unsupportedArguments,
        ),
        (
          '/setvar key=x {: /trigger :}',
          ChatCardSlashError.unsupportedArguments,
        ),
        (r'/setvar key=x "$(code)"', ChatCardSlashError.unsupportedArguments),
        ('/addvar key=x 0x10', ChatCardSlashError.invalidValue),
        ('/addvar key=x Infinity', ChatCardSlashError.invalidValue),
        ('/addvar key=x -9223372036854775808', ChatCardSlashError.invalidValue),
        ('/send as=system text', ChatCardSlashError.unsupportedArguments),
        ('/send /trigger', ChatCardSlashError.unsupportedArguments),
        ('/trigger await=true', ChatCardSlashError.unsupportedArguments),
      ];
      for (final (source, code) in invalid) {
        expect(await _run(commands, source), _error(code), reason: source);
      }
      expect(
        await _run(commands, List.filled(17, '/getvar x').join('|')),
        _error(ChatCardSlashError.limit),
      );
      expect(
        await _run(commands, '/send ${List.filled(8192, 'a').join()}'),
        _error(ChatCardSlashError.limit),
      );
    },
  );

  test('revoked or absent card authorization prevents execution', () async {
    final commands = _commands(
      isAuthorized: () => false,
      read: (_) => fail('unauthorized read'),
    );
    expect(
      await _run(commands, '/getvar x'),
      _error(ChatCardSlashError.unavailable),
    );
  });

  test(
    'send displays the exact pipe as opaque text and returns empty',
    () async {
      const data = 'eval("ignored") | /trigger {{danger}}';
      ChatCardSlashEffect? approved;
      final sent = <String>[];
      final commands = _commands(
        read: (_) => (revision: 19, values: {'payload': data}),
        confirm: (lease, effect) {
          expect(lease.isCurrent(), isTrue);
          expect(effect, isA<ChatCardSlashSend>());
          final proposal = effect as ChatCardSlashSend;
          expect(proposal.text, data);
          expect(proposal.expectedRevision, 19);
          approved = proposal;
          return true;
        },
        send: (lease, effect) {
          expect(lease.isCurrent(), isTrue);
          expect(effect, same(approved));
          sent.add(effect.text);
          return true;
        },
        trigger: (_, _) => fail('literal pipe data must not be evaluated'),
      );
      expect(await _run(commands, '/getvar payload | /send'), '');
      expect(sent, [data]);
    },
  );

  test(
    'effects need both trusted confirmation and the real callback',
    () async {
      final missingConfirmation = _commands(
        read: (_) => fail('unwired effect should fail before reading'),
        send: (_, _) => fail('send without confirmation'),
      );
      expect(
        await _run(missingConfirmation, '/send hello'),
        _error(ChatCardSlashError.unavailable),
      );
      final denied = _commands(
        confirm: (_, _) => false,
        trigger: (_, _) => fail('trigger without approval'),
      );
      expect(await _run(denied, '/trigger'), _error(ChatCardSlashError.denied));
    },
  );

  test('trigger returns the awaited generation owner result', () async {
    final entered = Completer<void>();
    final result = Completer<String>();
    ChatCardSlashEffect? approved;
    final commands = _commands(
      confirm: (_, effect) {
        approved = effect;
        return true;
      },
      trigger: (lease, effect) {
        expect(effect, same(approved));
        expect(effect.expectedRevision, 7);
        expect(lease.isCurrent(), isTrue);
        entered.complete();
        return result.future;
      },
    );
    var completed = false;
    final request = _run(commands, '/trigger').then((value) {
      completed = true;
      return value;
    });
    await entered.future;
    expect(completed, isFalse);
    result.complete('fake owner output');
    expect(await request, 'fake owner output');
  });

  test(
    'rejects mixed or chained effects before save, send or approval',
    () async {
      final commands = _commands(
        read: (_) => fail('non-atomic requests must be preflighted'),
        write: (_, _, _) => fail('non-atomic requests must not attempt save'),
        confirm: (_, _) =>
            fail('non-atomic requests must not ask for approval'),
        send: (_, _) => fail('non-atomic requests must not send'),
        trigger: (_, _) => fail('non-atomic requests must not trigger'),
      );
      for (final source in [
        '/setvar key=x 2 | /send hello',
        '/addvar key=x 2 | /trigger',
        // 相邻 /send | /trigger 已成为单个原子操作，这里改用其他链式组合。
        '/send hello | /getvar x',
        '/trigger | /getvar x',
      ]) {
        expect(
          await _run(commands, source),
          _error(ChatCardSlashError.nonAtomic),
          reason: source,
        );
      }
    },
  );

  test(
    'a bad pipe value after staging writes leaves them unpublished',
    () async {
      final original = <String, Object?>{'x': 'old'};
      final commands = _commands(read: (_) => (revision: 7, values: original));
      expect(
        await _run(commands, '/setvar key=x text | /addvar key=x {{pipe}}'),
        _error(ChatCardSlashError.invalidValue),
      );
      expect(original, {'x': 'old'});
    },
  );

  test('save failure never publishes staged changes or sends', () async {
    final original = <String, Object?>{'x': 'old'};
    final commands = _commands(
      read: (_) => (revision: 7, values: original),
      write: (_, revision, values) {
        expect(values['x'], 'new');
        return revision;
      },
      confirm: (_, _) => fail('save failure must not prompt'),
      send: (_, _) => fail('save failure must not send'),
    );
    expect(
      await _run(commands, '/setvar key=x new | /getvar x'),
      _error(ChatCardSlashError.saveFailed),
    );
    expect(original, {'x': 'old'});
  });

  test('send does not report success when the append is not saved', () async {
    final commands = _commands(confirm: (_, _) => true, send: (_, _) => false);
    expect(
      await _run(commands, '/send hello'),
      _error(ChatCardSlashError.saveFailed),
    );
  });

  test('revocation while reading stops the following write', () async {
    final registry = CompatibilityScriptLeaseRegistry();
    final read = Completer<ChatCardSlashVariables>();
    final entered = Completer<void>();
    final worker = Completer<Object?>();
    final commands = _commands(
      read: (_) {
        entered.complete();
        return read.future;
      },
    );
    final request = _run(
      commands,
      '/getvar x | /setvar key=y {{pipe}}',
      registry: registry,
      worker: worker,
    );
    final rejected = expectLater(request, throwsA(_rejection('stale')));
    await entered.future;
    registry.revoke(_identity, CompatibilityScriptRevocation.stale);
    await rejected;
    read.complete((revision: 7, values: {'x': 'old'}));
    expect(await worker.future, _error(ChatCardSlashError.revoked));
  });

  test('a late approval after the deadline cannot send', () async {
    var now = Duration.zero;
    final registry = CompatibilityScriptLeaseRegistry(monotonicNow: () => now);
    final confirmed = Completer<bool>();
    final entered = Completer<void>();
    final worker = Completer<Object?>();
    final commands = _commands(
      confirm: (_, _) {
        entered.complete();
        return confirmed.future;
      },
      send: (_, _) => fail('expired approval cannot send'),
    );
    final request = _run(
      commands,
      '/send hello',
      registry: registry,
      worker: worker,
    );
    final rejected = expectLater(request, throwsA(_rejection('timeout')));
    await entered.future;
    now = const Duration(seconds: 30);
    confirmed.complete(true);
    await rejected;
    expect(await worker.future, _error(ChatCardSlashError.revoked));
  });

  test(
    'generation receives native revocation and cannot return late',
    () async {
      final registry = CompatibilityScriptLeaseRegistry();
      final entered = Completer<void>();
      final worker = Completer<Object?>();
      final commands = _commands(
        confirm: (_, _) => true,
        trigger: (lease, _) async {
          entered.complete();
          expect(await lease.ended, CompatibilityScriptRevocation.closed);
          expect(lease.isCurrent(), isFalse);
          return 'late owner output';
        },
      );
      final request = _run(
        commands,
        '/trigger',
        registry: registry,
        worker: worker,
      );
      final rejected = expectLater(request, throwsA(_rejection('closed')));
      await entered.future;
      registry.revokeAll(CompatibilityScriptRevocation.closed);
      await rejected;
      expect(await worker.future, _error(ChatCardSlashError.revoked));
    },
  );
}

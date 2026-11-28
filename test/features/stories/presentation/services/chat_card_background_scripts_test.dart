// 使用惰性假运行器验证后台脚本授权、顺序、取消和延迟资源回收行为。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/services/character_script_inventory.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_background_scripts.dart';

Map<String, Object?> _script(
  String id, {
  bool enabled = true,
  String? content,
}) => {
  'type': 'script',
  'id': id,
  'name': 'Synthetic script',
  'enabled': enabled,
  'content': content ?? '/* inert fixture $id */',
};

CharacterScriptInventory _inventory(
  List<Object?> scripts, {
  String cardId = 'fake-card',
}) => CharacterScriptInventory.extract({
  'extensions': {
    'tavern_helper': {'scripts': scripts},
  },
}, cardId: cardId);

List<ChatCardBackgroundApproval> _approvals(
  CharacterScriptInventory inventory,
) => [
  for (final script in inventory.scripts)
    ChatCardBackgroundApproval.forReviewedScript(script),
];

Future<ChatCardBackgroundResult> _activate(
  ChatCardBackgroundScripts controller,
  CharacterScriptInventory? inventory, {
  bool enabled = true,
  Set<CharacterScriptIdentity>? selection,
  List<ChatCardBackgroundApproval>? approvals,
  String session = 'fake-session',
  String frame = 'fake-frame',
  bool Function()? current,
  bool Function(CharacterScript)? dependencies,
  Duration startup = const Duration(seconds: 5),
  Duration lifetime = const Duration(minutes: 5),
}) => controller.activate(
  sessionId: session,
  frameId: frame,
  inventory: inventory,
  selectedScripts:
      selection ?? inventory!.scripts.map((s) => s.identity).toSet(),
  approvals: approvals ?? (inventory == null ? [] : _approvals(inventory)),
  isCurrent: current ?? () => true,
  dependenciesAvailable: dependencies ?? (_) => true,
  enabled: enabled,
  startupTimeout: startup,
  lifetime: lifetime,
);

final class _Runner implements ChatCardBackgroundRunner {
  _Runner(
    this.id,
    this.log, {
    this.ready,
    this.released,
    this.failStart = false,
    this.failDispose = false,
  });

  final String id;
  final List<String> log;
  final Completer<void>? ready;
  final Completer<void>? released;
  final bool failStart;
  final bool failDispose;
  int starts = 0;
  int revokes = 0;
  int disposals = 0;

  @override
  Future<void> start() {
    starts++;
    log.add('start:$id');
    if (failStart) return Future.error(StateError('fake startup failure'));
    return ready?.future ?? Future.value();
  }

  @override
  void revoke() {
    revokes++;
    log.add('revoke:$id');
  }

  @override
  Future<void> dispose() {
    disposals++;
    log.add('dispose:$id');
    if (failDispose) return Future.error(StateError('fake cleanup failure'));
    return released?.future ?? Future.value();
  }
}

Future<void> _flush() async {
  for (var index = 0; index < 30; index++) {
    await Future<void>.value();
  }
}

void main() {
  test(
    'default disabled, invalid inventory and absent approval create nothing',
    () async {
      var calls = 0;
      final controller = ChatCardBackgroundScripts(
        createRunner: (_) async {
          calls++;
          return _Runner('unexpected', []);
        },
      );
      addTearDown(controller.dispose);
      final inventory = _inventory([_script('one')]);
      final result = await controller.activate(
        sessionId: 'session',
        frameId: 'frame',
        inventory: inventory,
        selectedScripts: {inventory.scripts.single.identity},
        approvals: _approvals(inventory),
        isCurrent: () => true,
        dependenciesAvailable: (_) => true,
      );
      expect(result.outcome, ChatCardBackgroundOutcome.disabled);
      expect(
        (await _activate(controller, null, selection: {})).outcome,
        ChatCardBackgroundOutcome.invalidInventory,
      );
      expect(
        (await _activate(controller, inventory, approvals: [])).outcome,
        ChatCardBackgroundOutcome.approvalRequired,
      );
      expect(calls, 0);
    },
  );

  test(
    'approval binds exact content, script ID and local card identity',
    () async {
      var calls = 0;
      final controller = ChatCardBackgroundScripts(
        createRunner: (_) async {
          calls++;
          return _Runner('unexpected', []);
        },
      );
      addTearDown(controller.dispose);
      final original = _inventory([_script('one', content: 'abc')]);
      expect(
        _approvals(original).single.contentDigest,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      for (final changed in [
        _inventory([_script('one', content: 'abc\n')]),
        _inventory([_script('two', content: 'abc')]),
        _inventory([_script('one', content: 'abc')], cardId: 'other-card'),
      ]) {
        expect(
          (await _activate(
            controller,
            changed,
            approvals: _approvals(original),
          )).outcome,
          ChatCardBackgroundOutcome.approvalRequired,
        );
      }
      expect(calls, 0);
    },
  );

  test(
    'selection follows inventory order and honors folder effective enabled',
    () async {
      final inventory = _inventory([
        _script('first'),
        {
          'type': 'folder',
          'id': 'off',
          'name': 'Synthetic folder',
          'enabled': false,
          'scripts': [_script('hidden')],
        },
        {
          'type': 'folder',
          'id': 'on',
          'name': 'Synthetic folder',
          'enabled': true,
          'scripts': [_script('middle'), _script('disabled', enabled: false)],
        },
        _script('unselected'),
        _script('last'),
      ]);
      final log = <String>[];
      final runners = <_Runner>[];
      final controller = ChatCardBackgroundScripts(
        createRunner: (request) async {
          final id = request.identity.externalId;
          log.add('create:$id');
          final runner = _Runner(id, log);
          runners.add(runner);
          return runner;
        },
      );
      addTearDown(controller.dispose);
      final selection = inventory.scripts.reversed
          .where((s) => s.identity.externalId != 'unselected')
          .map((s) => s.identity)
          .toSet();
      final result = await _activate(
        controller,
        inventory,
        selection: selection,
      );
      expect(result.outcome, ChatCardBackgroundOutcome.running);
      expect(result.runningScripts.map((s) => s.externalId), [
        'first',
        'middle',
        'last',
      ]);
      expect(log, [
        'create:first',
        'start:first',
        'create:middle',
        'start:middle',
        'create:last',
        'start:last',
      ]);
      expect(await controller.stop(), ChatCardBackgroundOutcome.stopped);
      await controller.stop();
      await controller.dispose();
      expect(log.skip(6), [
        'revoke:last',
        'dispose:last',
        'revoke:middle',
        'dispose:middle',
        'revoke:first',
        'dispose:first',
      ]);
      for (final runner in runners) {
        expect((runner.starts, runner.revokes, runner.disposals), (1, 1, 1));
      }
    },
  );

  test(
    'no child is marked running before ready; next child waits for ready',
    () async {
      final inventory = _inventory([_script('one'), _script('two')]);
      final ready = Completer<void>();
      final log = <String>[];
      final controller = ChatCardBackgroundScripts(
        createRunner: (request) async {
          final id = request.identity.externalId;
          log.add('create:$id');
          return _Runner(id, log, ready: id == 'one' ? ready : null);
        },
      );
      addTearDown(controller.dispose);
      final activation = _activate(controller, inventory);
      await _flush();
      expect(log, ['create:one', 'start:one']);
      expect(controller.runningScripts, isEmpty);
      ready.complete();
      expect((await activation).outcome, ChatCardBackgroundOutcome.running);
      expect(controller.runningScripts, hasLength(2));
    },
  );

  test(
    'dependency unavailable preflights entire group before creation',
    () async {
      var calls = 0;
      final inventory = _inventory([_script('one'), _script('two')]);
      final controller = ChatCardBackgroundScripts(
        createRunner: (_) async {
          calls++;
          return _Runner('unexpected', []);
        },
      );
      addTearDown(controller.dispose);
      final result = await _activate(
        controller,
        inventory,
        dependencies: (script) => script.identity.externalId != 'two',
      );
      expect(result.outcome, ChatCardBackgroundOutcome.dependencyUnavailable);
      expect(calls, 0);
    },
  );

  test(
    'cancellation before create completion disposes late handle without start',
    () async {
      final creation = Completer<ChatCardBackgroundRunner>();
      final runner = _Runner('late', []);
      late ChatCardBackgroundRequest request;
      final controller = ChatCardBackgroundScripts(
        createRunner: (value) {
          request = value;
          return creation.future;
        },
      );
      addTearDown(controller.dispose);
      final activation = _activate(controller, _inventory([_script('one')]));
      await _flush();
      final stopping = controller.stop();
      expect(request.lease.isCurrent, isFalse);
      expect((await activation).outcome, ChatCardBackgroundOutcome.stopped);
      creation.complete(runner);
      expect(await stopping, ChatCardBackgroundOutcome.stopped);
      expect((runner.starts, runner.revokes, runner.disposals), (0, 1, 1));
    },
  );

  test(
    'session and frame replacements wait for old disposal before creating',
    () async {
      for (final changeSession in [true, false]) {
        final released = Completer<void>();
        final oldRunner = _Runner('old', [], released: released);
        final nextRunner = _Runner('next', []);
        final requests = <ChatCardBackgroundRequest>[];
        final controller = ChatCardBackgroundScripts(
          createRunner: (request) async {
            requests.add(request);
            return requests.length == 1 ? oldRunner : nextRunner;
          },
        );
        addTearDown(controller.dispose);
        final inventory = _inventory([_script('one')]);
        await _activate(controller, inventory);
        final replacement = _activate(
          controller,
          inventory,
          session: changeSession ? 'new-session' : 'fake-session',
          frame: changeSession ? 'fake-frame' : 'new-frame',
        );
        expect(requests.first.lease.isCurrent, isFalse);
        await _flush();
        expect(requests, hasLength(1));
        released.complete();
        expect((await replacement).outcome, ChatCardBackgroundOutcome.running);
        expect(requests, hasLength(2));
        expect((oldRunner.revokes, oldRunner.disposals), (1, 1));
        await controller.dispose();
      }
    },
  );

  test(
    'late ready after replacement cannot revive old runner or double-dispose',
    () async {
      final ready = Completer<void>();
      final oldRunner = _Runner('old', [], ready: ready);
      final nextRunner = _Runner('next', []);
      var count = 0;
      final controller = ChatCardBackgroundScripts(
        createRunner: (_) async => count++ == 0 ? oldRunner : nextRunner,
      );
      addTearDown(controller.dispose);
      final inventory = _inventory([_script('one')]);
      final old = _activate(controller, inventory);
      await _flush();
      final next = _activate(controller, inventory, frame: 'replacement');
      expect((await old).outcome, ChatCardBackgroundOutcome.superseded);
      expect((await next).outcome, ChatCardBackgroundOutcome.running);
      ready.complete();
      await _flush();
      expect(
        (oldRunner.starts, oldRunner.revokes, oldRunner.disposals),
        (1, 1, 1),
      );
      expect(nextRunner.disposals, 0);
      expect(controller.runningScripts, hasLength(1));
    },
  );

  test('late creation blocks replacement until disposed and skips intermediate group', () async {
    final creation = Completer<ChatCardBackgroundRunner>();
    final lateRunner = _Runner('late', []);
    var calls = 0;
    final controller = ChatCardBackgroundScripts(
      createRunner: (_) {
        calls++;
        return calls == 1
            ? creation.future
            : Future.value(_Runner('current', []));
      },
    );
    addTearDown(controller.dispose);
    final inventory = _inventory([_script('one')]);
    final first = _activate(controller, inventory);
    await _flush();
    final middle = _activate(controller, inventory, frame: 'middle');
    final last = _activate(controller, inventory, frame: 'last');
    expect((await first).outcome, ChatCardBackgroundOutcome.superseded);
    expect((await middle).outcome, ChatCardBackgroundOutcome.superseded);
    await _flush();
    expect(calls, 1);
    creation.complete(lateRunner);
    expect((await last).outcome, ChatCardBackgroundOutcome.running);
    expect(calls, 2);
    expect(
      (lateRunner.starts, lateRunner.revokes, lateRunner.disposals),
      (0, 1, 1),
    );
  });

  test(
    'invalidation and dependency loss revoke ready runners on lease checks',
    () async {
      for (final dependencyLoss in [true, false]) {
        var current = true;
        var available = true;
        late ChatCardBackgroundRequest request;
        final runner = _Runner('one', []);
        final controller = ChatCardBackgroundScripts(
          createRunner: (value) async {
            request = value;
            return runner;
          },
        );
        addTearDown(controller.dispose);
        await _activate(
          controller,
          _inventory([_script('one')]),
          current: () => current,
          dependencies: (_) => available,
        );
        if (dependencyLoss) {
          available = false;
        } else {
          current = false;
        }
        expect(request.lease.isCurrent, isFalse);
        await request.lease.cancelled;
        expect(controller.runningScripts, isEmpty);
        await controller.stop();
        expect((runner.revokes, runner.disposals), (1, 1));
      }
    },
  );

  test('startup failure rolls back ready siblings and event attachments exactly once', () async {
    final log = <String>[];
    final runners = <_Runner>[];
    final attached = <String>[];
    final detached = <String>[];
    final controller = ChatCardBackgroundScripts(
      createRunner: (request) async {
        final id = request.identity.externalId;
        final runner = _Runner(id, log, failStart: id == 'two');
        runners.add(runner);
        return runner;
      },
      attachEvents: (request, _) {
        attached.add(request.identity.externalId);
        return () => detached.add(request.identity.externalId);
      },
    );
    addTearDown(controller.dispose);
    final result = await _activate(
      controller,
      _inventory([_script('one'), _script('two')]),
    );
    expect(result.outcome, ChatCardBackgroundOutcome.runnerFailed);
    await controller.stop();
    expect(attached, ['one', 'two']);
    expect(detached, ['two', 'one']);
    expect(controller.runningScripts, isEmpty);
    for (final runner in runners) {
      expect((runner.revokes, runner.disposals), (1, 1));
    }
  });

  test(
    'startup deadline revokes pending start and consumes late error',
    () async {
      final ready = Completer<void>();
      final runner = _Runner('one', [], ready: ready);
      final controller = ChatCardBackgroundScripts(
        createRunner: (_) async => runner,
      );
      addTearDown(controller.dispose);
      final result = await _activate(
        controller,
        _inventory([_script('one')]),
        startup: const Duration(milliseconds: 10),
      );
      expect(result.outcome, ChatCardBackgroundOutcome.deadlineExceeded);
      ready.completeError(StateError('fake late startup failure'));
      await controller.stop();
      expect((runner.revokes, runner.disposals), (1, 1));
      expect(controller.runningScripts, isEmpty);
    },
  );

  test(
    'lifetime deadline revokes a ready child and event attachment',
    () async {
      final runner = _Runner('one', []);
      late ChatCardBackgroundRequest request;
      var detached = 0;
      final controller = ChatCardBackgroundScripts(
        createRunner: (value) async {
          request = value;
          return runner;
        },
        attachEvents: (_, _) => () {
          detached++;
        },
      );
      addTearDown(controller.dispose);
      expect(
        (await _activate(
          controller,
          _inventory([_script('one')]),
          lifetime: const Duration(milliseconds: 20),
        )).outcome,
        ChatCardBackgroundOutcome.running,
      );
      await request.lease.cancelled;
      await controller.stop();
      expect(controller.runningScripts, isEmpty);
      expect(detached, 1);
      expect((runner.revokes, runner.disposals), (1, 1));
    },
  );

  test('hung factory reports cleanup timeout, bounds creation, and cleans late handle', () async {
    final creation = Completer<ChatCardBackgroundRunner>();
    final runner = _Runner('late', []);
    var calls = 0;
    final controller = ChatCardBackgroundScripts(
      createRunner: (_) {
        calls++;
        return creation.future;
      },
      cleanupTimeout: const Duration(milliseconds: 10),
    );
    addTearDown(controller.dispose);
    final inventory = _inventory([_script('one')]);
    final first = _activate(controller, inventory);
    await _flush();
    expect(await controller.stop(), ChatCardBackgroundOutcome.cleanupTimedOut);
    expect((await first).outcome, ChatCardBackgroundOutcome.stopped);
    expect(
      (await _activate(controller, inventory)).outcome,
      ChatCardBackgroundOutcome.cleanupTimedOut,
    );
    expect(calls, 1);
    creation.complete(runner);
    expect(await controller.stop(), ChatCardBackgroundOutcome.stopped);
    expect((runner.starts, runner.revokes, runner.disposals), (0, 1, 1));
  });

  test('failed disposal is reported and prevents future activation', () async {
    final runner = _Runner('one', [], failDispose: true);
    var calls = 0;
    final controller = ChatCardBackgroundScripts(
      createRunner: (_) async {
        calls++;
        return runner;
      },
    );
    addTearDown(controller.dispose);
    final inventory = _inventory([_script('one')]);
    await _activate(controller, inventory);
    expect(await controller.stop(), ChatCardBackgroundOutcome.cleanupFailed);
    expect(
      (await _activate(controller, inventory)).outcome,
      ChatCardBackgroundOutcome.cleanupFailed,
    );
    expect(calls, 1);
    expect(runner.disposals, 1);
  });

  test(
    'invalid inventory update immediately revokes old authorization',
    () async {
      final runner = _Runner('one', []);
      final controller = ChatCardBackgroundScripts(
        createRunner: (_) async => runner,
      );
      addTearDown(controller.dispose);
      await _activate(controller, _inventory([_script('one')]));
      expect(
        (await _activate(controller, null, selection: {})).outcome,
        ChatCardBackgroundOutcome.invalidInventory,
      );
      expect(controller.runningScripts, isEmpty);
      await controller.stop();
      expect((runner.revokes, runner.disposals), (1, 1));
    },
  );

  test('selection and resource bounds reject before runner creation', () async {
    var calls = 0;
    final controller = ChatCardBackgroundScripts(
      createRunner: (_) async {
        calls++;
        return _Runner('unexpected', []);
      },
    );
    addTearDown(controller.dispose);
    final inventory = _inventory([_script('one')]);
    expect(
      (await _activate(controller, inventory, selection: {})).outcome,
      ChatCardBackgroundOutcome.emptySelection,
    );
    expect(
      (await _activate(
        controller,
        inventory,
        selection: {(cardId: 'fake-card', externalId: 'unknown')},
      )).outcome,
      ChatCardBackgroundOutcome.invalidSelection,
    );
    expect(
      (await _activate(
        controller,
        _inventory([
          for (var i = 0; i <= ChatCardBackgroundScripts.maxScripts; i++)
            _script('script-$i'),
        ]),
      )).outcome,
      ChatCardBackgroundOutcome.limitExceeded,
    );
    await controller.dispose();
    expect(
      (await _activate(controller, inventory)).outcome,
      ChatCardBackgroundOutcome.disposed,
    );
    expect(calls, 0);
  });

  test('unapproved later script prevents all creation and disabled selection stays inert', () async {
    var calls = 0;
    final controller = ChatCardBackgroundScripts(
      createRunner: (_) async {
        calls++;
        return _Runner('unexpected', []);
      },
    );
    addTearDown(controller.dispose);
    final inventory = _inventory([_script('one'), _script('two')]);
    expect(
      (await _activate(
        controller,
        inventory,
        approvals: [
          ChatCardBackgroundApproval.forReviewedScript(inventory.scripts.first),
        ],
      )).outcome,
      ChatCardBackgroundOutcome.approvalRequired,
    );
    final disabled = _inventory([_script('disabled', enabled: false)]);
    expect(
      (await _activate(controller, disabled, approvals: [])).outcome,
      ChatCardBackgroundOutcome.emptySelection,
    );
    expect(calls, 0);
  });

  test(
    'source and alternate code metadata remain inert and never replace content',
    () async {
      final inventory = _inventory([
        {
          ..._script('one'),
          'source': 'https://example.invalid/inert.js',
          'code': '/* alternate inert fixture */',
          'dependencies': ['opaque-fake-dependency'],
        },
      ]);
      late ChatCardBackgroundRequest request;
      final controller = ChatCardBackgroundScripts(
        createRunner: (value) async {
          request = value;
          return _Runner('one', []);
        },
      );
      addTearDown(controller.dispose);
      await _activate(controller, inventory);
      expect(request.content, '/* inert fixture one */');
      expect(request.contentDigest, _approvals(inventory).single.contentDigest);
      expect(request.script.source, 'https://example.invalid/inert.js');
      expect(request.script.dependencies, ['opaque-fake-dependency']);
    },
  );

  test('stale session while awaiting ready never publishes running', () async {
    var current = true;
    final ready = Completer<void>();
    final runner = _Runner('one', [], ready: ready);
    final controller = ChatCardBackgroundScripts(
      createRunner: (_) async => runner,
    );
    addTearDown(controller.dispose);
    final activation = _activate(
      controller,
      _inventory([_script('one')]),
      current: () => current,
    );
    await _flush();
    current = false;
    ready.complete();
    expect((await activation).outcome, ChatCardBackgroundOutcome.stale);
    await controller.stop();
    expect(controller.runningScripts, isEmpty);
    expect((runner.revokes, runner.disposals), (1, 1));
  });

  test(
    'factory and event attachment errors release earlier children',
    () async {
      for (final failAttachment in [false, true]) {
        final runners = <_Runner>[];
        final controller = ChatCardBackgroundScripts(
          createRunner: (request) async {
            if (!failAttachment && request.identity.externalId == 'two') {
              throw StateError('fake factory failure');
            }
            final runner = _Runner(request.identity.externalId, []);
            runners.add(runner);
            return runner;
          },
          attachEvents: (request, _) {
            if (failAttachment && request.identity.externalId == 'two') {
              throw StateError('fake event attachment failure');
            }
            return () {};
          },
        );
        addTearDown(controller.dispose);
        expect(
          (await _activate(
            controller,
            _inventory([_script('one'), _script('two')]),
          )).outcome,
          ChatCardBackgroundOutcome.runnerFailed,
        );
        expect(await controller.stop(), ChatCardBackgroundOutcome.stopped);
        expect(runners, hasLength(failAttachment ? 2 : 1));
        for (final runner in runners) {
          expect((runner.revokes, runner.disposals), (1, 1));
        }
        if (failAttachment) expect(runners.last.starts, 0);
      }
    },
  );
}

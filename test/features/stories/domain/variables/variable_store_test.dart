// 验证变量作用域、合并优先级、消息 swipe、宏访问、输入边界与异步写入冲突。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_macro_resolver.dart';
import 'package:nyx/features/stories/domain/variables/variable_store.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';

final class _MemoryWriter implements VariableWritePort {
  int? nextRevision;
  final operations = <VariableWriteOperation>[];

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) async {
    operations.add(operation);
    return nextRevision ?? expectedRevision + 1;
  }
}

VariableStore _store(_MemoryWriter writer, {RuntimeVariablePort? runtime}) => VariableStore(
  snapshot: VariableSnapshot(
    revision: 4,
    values: {
      VariableAddress.global(): {'name': 'global', 'score': 2},
      VariableAddress.character('char-a'): {'name': 'character'},
      VariableAddress.chat('chat-a'): {'name': 'chat', 'score': 3},
      VariableAddress.message(
        chatId: 'chat-a',
        messageId: 'msg-a',
        swipeId: 0,
      ): {
        'name': 'first swipe',
        'stat': {'hp': 12},
      },
      VariableAddress.message(
        chatId: 'chat-a',
        messageId: 'msg-a',
        swipeId: 1,
      ): {'name': 'second swipe'},
      VariableAddress.message(
        chatId: 'chat-b',
        messageId: 'msg-a',
        swipeId: 0,
      ): {'name': 'other chat'},
    },
  ),
  writer: writer,
  runtime: runtime,
);

void main() {
  group('scope isolation and merge precedence', () {
    test('later scopes override earlier scopes by key', () {
      final store = _store(_MemoryWriter());
      expect(
        store.mergedMessage(
          characterId: 'char-a',
          chatId: 'chat-a',
          messageId: 'msg-a',
          swipeId: 0,
        ),
        {
          'name': 'first swipe',
          'score': 3,
          'stat': {'hp': 12},
        },
      );
      expect(
        store.mergedScript(
          characterId: 'char-a',
          scriptId: 'script-a',
          chatId: 'chat-a',
        )['name'],
        'chat',
      );
    });

    test('message values isolate by chat, message, and swipe', () {
      final store = _store(_MemoryWriter());
      expect(
        store.get(
          VariableAddress.message(
            chatId: 'chat-a',
            messageId: 'msg-a',
            swipeId: 0,
          ),
          'name',
        ),
        'first swipe',
      );
      expect(
        store.get(
          VariableAddress.message(
            chatId: 'chat-a',
            messageId: 'msg-a',
            swipeId: 1,
          ),
          'name',
        ),
        'second swipe',
      );
      expect(
        store.get(
          VariableAddress.message(
            chatId: 'chat-b',
            messageId: 'msg-a',
            swipeId: 0,
          ),
          'name',
        ),
        'other chat',
      );
      expect(
        store.values(VariableAddress.message(
          chatId: 'chat-a',
          messageId: 'msg-b',
          swipeId: 0,
        )),
        isEmpty,
      );
    });

    test('character and chat writes never overwrite neighboring owners', () {
      final store = _store(_MemoryWriter());
      store.set(VariableAddress.character('char-b'), 'name', 'another character');
      store.set(VariableAddress.chat('chat-b'), 'name', 'another chat');
      expect(store.get(VariableAddress.character('char-a'), 'name'), 'character');
      expect(store.get(VariableAddress.character('char-b'), 'name'), 'another character');
      expect(store.get(VariableAddress.chat('chat-a'), 'name'), 'chat');
      expect(store.get(VariableAddress.chat('chat-b'), 'name'), 'another chat');
      expect(store.get(VariableAddress.global(), 'name'), 'global');
    });

    test('script merge uses global, character, script, then chat precedence', () {
      final runtime = _RuntimePort();
      runtime.scripts['one'] = {
        'scriptOnly': true,
        'scriptWins': 'script',
        'chatWins': 'script',
        'scriptNull': null,
        'chatNull': 'script',
        'nested': {'script': true},
      };
      final store = VariableStore(
        snapshot: VariableSnapshot(
          revision: 0,
          values: {
            VariableAddress.global(): {
              'globalOnly': true,
              'characterWins': 'global',
              'scriptWins': 'global',
              'chatWins': 'global',
              'scriptNull': 'global',
              'nested': {'global': true},
            },
            VariableAddress.character('char-a'): {
              'characterOnly': true,
              'characterWins': 'character',
              'scriptWins': 'character',
              'chatWins': 'character',
              'scriptNull': 'character',
              'nested': {'character': true},
            },
            VariableAddress.chat('chat-a'): {
              'chatOnly': true,
              'chatWins': 'chat',
              'chatNull': null,
            },
          },
        ),
        writer: _MemoryWriter(),
        runtime: runtime,
      );
      expect(
        store.mergedScript(
          characterId: 'char-a',
          scriptId: 'one',
          chatId: 'chat-a',
        ),
        {
          'globalOnly': true,
          'characterOnly': true,
          'scriptOnly': true,
          'chatOnly': true,
          'characterWins': 'character',
          'scriptWins': 'script',
          'chatWins': 'chat',
          'scriptNull': null,
          'chatNull': null,
          'nested': {'script': true},
        },
      );
    });

    test('script merges read live values from only the requested instance', () {
      final runtime = _RuntimePort();
      runtime.scripts['two'] = {'local': 7, 'secondOnly': true};
      final store = _store(_MemoryWriter(), runtime: runtime);
      final original = store.mergedScript(
        characterId: 'char-a',
        scriptId: 'one',
        chatId: 'chat-a',
      );
      expect(original['local'], 1);
      runtime.scripts['one'] = {'local': 3};
      expect(store.mergedScript(
        characterId: 'char-a',
        scriptId: 'one',
        chatId: 'chat-a',
      ), {'name': 'chat', 'score': 3, 'local': 3});
      expect(store.mergedScript(
        characterId: 'char-a',
        scriptId: 'two',
        chatId: 'chat-a',
      ), {'name': 'chat', 'score': 3, 'local': 7, 'secondOnly': true});
      expect(original['local'], 1);
      expect(store.replaceScriptRuntimeValues('two', {'local': 8}), isTrue);
      expect(store.mergedScript(
        characterId: 'char-a',
        scriptId: 'two',
        chatId: 'chat-a',
      ), {'name': 'chat', 'score': 3, 'local': 8});
      expect(store.scriptRuntimeValues('one'), {'local': 3});
    });

    test('script instances are isolated and runtime values are not persisted', () async {
      final runtime = _RuntimePort();
      final writer = _MemoryWriter();
      final store = _store(writer, runtime: runtime);
      final snapshot = store.snapshot;
      expect(store.scriptRuntimeValues('one')['local'], 1);
      expect(store.extensionRuntimeValues('ext-one')['secret'], false);
      expect(store.replaceScriptRuntimeValues('one', {'local': 2}), isTrue);
      expect(store.scriptRuntimeValues('one')['local'], 2);
      expect(store.scriptRuntimeValues('two').containsKey('local'), isFalse);
      expect(store.replaceExtensionRuntimeValues('ext-one', {'setting': 'x'}), isTrue);
      expect(store.extensionRuntimeValues('ext-two').containsKey('setting'), isFalse);
      expect(store.mergedScript(
        characterId: 'char-a',
        scriptId: 'one',
        chatId: 'chat-a',
      )['local'], 2);
      expect(store.mergedScript(
        characterId: 'char-a',
        scriptId: 'two',
        chatId: 'chat-a',
      ).containsKey('local'), isFalse);
      expect(store.mergedScript(
        characterId: 'char-a',
        scriptId: 'one',
        chatId: 'chat-a',
      )['name'], 'chat');
      expect(store.snapshot.values.values.any(
        (table) => table.entries.containsKey('local') ||
            table.entries.containsKey('secret') ||
            table.entries.containsKey('setting'),
      ), isFalse);
      expect(identical(store.snapshot, snapshot), isTrue);
      expect(store.revision, snapshot.revision);
      expect(store.pendingOperationCount, 0);
      expect(await store.flush(), isTrue);
      expect(writer.operations, isEmpty);
      expect(identical(store.snapshot, snapshot), isTrue);
    });
  });

  group('macros', () {
    test('expands get, set, getglobal, increment and message path macros', () {
      final store = _store(_MemoryWriter());
      final resolver = VariableMacroResolver(
        store: store,
        chatId: 'chat-a',
        allowWrites: true,
        message: VariableAddress.message(
          chatId: 'chat-a',
          messageId: 'msg-a',
          swipeId: 0,
        ),
      );
      final context = MacroContext(charName: 'Synthetic');
      expect(
        expandMacros(
          '{{getvar::name}} {{getglobalvar::name}} {{get_message_variable::stat.hp}}',
          context,
          variables: resolver,
        ),
        'chat global 12',
      );
      expect(
        expandMacros(
          '{{setvar::mood::calm}}{{getvar::mood}}',
          context,
          variables: resolver,
        ),
        'calm',
      );
      expect(
        expandMacros('{{incvar::score}} {{decvar::score}}', context, variables: resolver),
        '4 3',
      );
      expect(store.pendingOperationCount, 3);
    });

    test('swipe macro binds only the requested swipe and chat', () {
      final store = _store(_MemoryWriter());
      String expand(int swipeId) => expandMacros(
        '{{get_message_variable::stat.hp}} {{get_message_variable::name}}',
        MacroContext(charName: 'Synthetic'),
        variables: VariableMacroResolver(
          store: store,
          chatId: 'chat-a',
          message: VariableAddress.message(
            chatId: 'chat-a',
            messageId: 'msg-a',
            swipeId: swipeId,
          ),
        ),
      );

      expect(expand(0), '12 first swipe');
      expect(expand(1), ' second swipe');
    });

    test('message path handles array indexes, escaped dots and metadata', () {
      final store = VariableStore(
        snapshot: VariableSnapshot(
          revision: 0,
          values: {
            VariableAddress.message(
              chatId: 'chat-a',
              messageId: 'msg-a',
              swipeId: 0,
            ): {
              'profile.name': 'literal',
              'items': [
                {'label': 'first'},
              ],
              r'$meta': 'hidden',
              'nested': {r'$private': 'hidden', 'visible': 'shown'},
            },
          },
        ),
        writer: _MemoryWriter(),
      );
      final message = VariableAddress.message(
        chatId: 'chat-a',
        messageId: 'msg-a',
        swipeId: 0,
      );
      expect(store.valueAt(message, r'profile\.name'), 'literal');
      expect(store.valueAt(message, 'items[0].label'), 'first');
      final resolver = VariableMacroResolver(
        store: store,
        chatId: 'chat-a',
        message: message,
      );
      expect(
        expandMacros(
          '{{get_message_variable::nested}}',
          MacroContext(charName: 'Synthetic'),
          variables: resolver,
        ),
        '{"visible":"shown"}',
      );
    });

    test('increment of a missing value starts at one and bad numbers stay put', () {
      final store = _store(_MemoryWriter());
      final resolver = VariableMacroResolver(
        store: store,
        chatId: 'chat-a',
        allowWrites: true,
      );
      final context = MacroContext(charName: 'Synthetic');
      expect(expandMacros('{{incvar::fresh}}', context, variables: resolver), '1');
      store.set(VariableAddress.chat('chat-a'), 'bad', true);
      expect(expandMacros('{{incvar::bad}}', context, variables: resolver), '{{incvar::bad}}');
      expect(store.get(VariableAddress.chat('chat-a'), 'bad'), true);
    });

    test('keeps unsupported, malformed, and escaped macros unchanged', () {
      final store = _store(_MemoryWriter());
      final resolver = VariableMacroResolver(store: store, chatId: 'chat-a');
      final context = MacroContext(charName: 'Synthetic');
      expect(
        expandMacros(
          r'\{\{getvar::name\}\} {{getvar}} {{unknown::x}}',
          context,
          variables: resolver,
        ),
        '{{getvar::name}} {{getvar}} {{unknown::x}}',
      );
    });
  });

  group('bounded values and writes', () {
    test('rejects non-finite numbers and bounds identifiers/swipes', () {
      expect(
        () => VariableSnapshot(
          revision: 0,
          values: {VariableAddress.chat('chat'): {'n': double.infinity}},
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
      expect(
        () => VariableAddress.message(
          chatId: 'chat',
          messageId: 'message',
          swipeId: VariableAddress.maxSwipeId + 1,
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
      expect(
        () => VariableAddress.chat('x' * (VariableAddress.maxIdLength + 1)),
        throwsA(isA<ChatSessionFailure>()),
      );
    });

    test('returns false on revision conflict and freezes further writes', () async {
      final writer = _MemoryWriter()..nextRevision = 12;
      final store = _store(writer);
      expect(store.set(VariableAddress.chat('chat-a'), 'mood', 'calm'), isTrue);
      expect(await store.flush(), isFalse);
      expect(store.needsReset, isTrue);
      expect(store.set(VariableAddress.chat('chat-a'), 'mood', 'angry'), isFalse);
      expect(writer.operations.single.opId, isNotEmpty);
      expect(writer.operations.single.address, VariableAddress.chat('chat-a'));
    });

    test('preserves pending operations when persistence throws', () async {
      final writer = _ThrowingWriter();
      final store = VariableStore(
        snapshot: VariableSnapshot(revision: 0, values: const {}),
        writer: writer,
      );
      expect(store.set(VariableAddress.global(), 'score', 1), isTrue);
      expect(await store.flush(), isFalse);
      expect(store.pendingOperationCount, 1);
      expect(store.needsReset, isTrue);
    });

    test('does not advance revision before sequential acknowledgements', () async {
      final writer = _MemoryWriter();
      final store = _store(writer);
      store.set(VariableAddress.chat('chat-a'), 'first', 1);
      store.set(VariableAddress.chat('chat-a'), 'second', 2);
      expect(store.revision, 4);
      expect(await store.flush(), isTrue);
      expect(store.revision, 6);
      expect(writer.operations.map((operation) => operation.expectedRevision), [4, 5]);
      expect(writer.operations.map((operation) => operation.opId).toSet().length, 2);
      expect(writer.operations.every(
        (operation) => operation.address == VariableAddress.chat('chat-a'),
      ), isTrue);
    });

    test('bounds value depth, strings, and operation queue', () {
      final store = _store(_MemoryWriter());
      expect(
        () => store.set(
          VariableAddress.chat('chat-a'),
          'large',
          'x' * (VariableValues.maxStringLength + 1),
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
      expect(
        () => store.set(
          VariableAddress.chat('chat-a'),
          'deep',
          _nested(VariableValues.maxDepth + 2),
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
      for (var index = 0; index < VariableStore.maxPendingOperations; index++) {
        expect(
          store.replace(VariableAddress.global(), {'value': index}),
          isTrue,
        );
      }
      expect(
        () => store.set(VariableAddress.global(), 'too-many', true),
        throwsA(isA<ChatSessionFailure>()),
      );
    });

    test('rejects queue byte overflow before changing the optimistic mirror', () {
      final store = _store(_MemoryWriter());
      final address = VariableAddress.global();
      final text = 'x' * VariableValues.maxStringLength;
      final values = <String, Object?>{'first': text, 'second': text};
      for (var index = 0; index < 7; index++) {
        expect(store.replace(address, values), isTrue);
      }
      expect(
        () => store.replace(address, {...values, 'extra': true}),
        throwsA(isA<ChatSessionFailure>()),
      );
      expect(store.pendingOperationCount, 7);
      expect(store.values(address).containsKey('extra'), isFalse);
    });

    test('cannot reset while a flush is awaiting the owner', () async {
      final writer = _BlockingWriter();
      final store = VariableStore(
        snapshot: VariableSnapshot(revision: 0, values: const {}),
        writer: writer,
      );
      store.set(VariableAddress.global(), 'value', 1);
      final flushing = store.flush();
      expect(store.reset(VariableSnapshot(revision: 5, values: const {})), isFalse);
      writer.release();
      expect(await flushing, isTrue);
      expect(store.reset(VariableSnapshot(revision: 5, values: const {})), isTrue);
      expect(store.revision, 5);
    });

    test('flush shares its future and includes writes queued while awaiting', () async {
      final writer = _BlockingWriter();
      final store = VariableStore(
        snapshot: VariableSnapshot(revision: 0, values: const {}),
        writer: writer,
      );
      final address = VariableAddress.global();
      store.set(address, 'value', 1);
      final flushing = store.flush();
      expect(identical(store.flush(), flushing), isTrue);
      store.set(address, 'value', 2);
      expect(store.get(address, 'value'), 2);
      writer.release();
      expect(await flushing, isTrue);
      expect(writer.expectedRevisions, [0, 1]);
      expect(store.revision, 2);
      expect(store.pendingOperationCount, 0);
    });

    test('installs the reset gate before a synchronous host callback', () async {
      late VariableStore store;
      var resetAccepted = true;
      final writer = _ReentrantWriter(() {
        resetAccepted = store.reset(
          VariableSnapshot(revision: 20, values: const {}),
        );
      });
      store = VariableStore(
        snapshot: VariableSnapshot(revision: 0, values: const {}),
        writer: writer,
      );
      store.set(VariableAddress.global(), 'value', 1);
      expect(await store.flush(), isTrue);
      expect(resetAccepted, isFalse);
      expect(store.revision, 1);
    });

    test('competing mirrors require an authoritative reset after CAS conflict', () async {
      final writer = _CasWriter();
      VariableStore mirror() => VariableStore(
        snapshot: VariableSnapshot(revision: 0, values: const {}),
        writer: writer,
      );
      final first = mirror();
      final second = mirror();
      final address = VariableAddress.global();
      first.set(address, 'score', 1);
      second.set(address, 'score', 9);
      expect(await first.flush(), isTrue);
      expect(await second.flush(), isFalse);
      expect(second.needsReset, isTrue);
      expect(second.pendingOperationCount, 1);
      expect(second.get(address, 'score'), 9);
      expect(second.reset(first.snapshot), isTrue);
      expect(second.get(address, 'score'), 1);
      expect(second.adjust(address, 'score', 1), isTrue);
      expect(await second.flush(), isTrue);
      expect(second.revision, 2);
    });

    test('numeric operations reject invalid values without adding operations', () {
      final store = _store(_MemoryWriter());
      final address = VariableAddress.chat('chat-a');
      for (final value in [true, '', ' ', 'NaN', 'Infinity', 'words', [], {}]) {
        store.set(address, 'number', value);
        final pending = store.pendingOperationCount;
        expect(store.adjust(address, 'number', 1), isFalse);
        expect(store.pendingOperationCount, pending);
        expect(store.get(address, 'number'), value);
      }
      store.set(address, 'number', '1e308');
      expect(store.adjust(address, 'number', 1e308), isFalse);
      expect(store.adjust(address, 'number', double.nan), isFalse);
      expect(store.adjust(address, 'number', double.infinity), isFalse);
      store.set(address, 'number', ' 2.5 ');
      expect(store.adjust(address, 'number', -1), isTrue);
      expect(store.get(address, 'number'), 1.5);
      store.set(address, 'number', null);
      expect(store.adjust(address, 'number', -1), isTrue);
      expect(store.get(address, 'number'), -1);
      expect(store.delete(address, 'number'), isTrue);
      expect(store.delete(address, 'number'), isFalse);
    });

    test('read-only macro resolver preserves write macros verbatim', () {
      final resolver = VariableMacroResolver(
        store: _store(_MemoryWriter()),
        chatId: 'chat-a',
      );
      expect(
        expandMacros(
          'before {{setvar::name::changed}} after',
          MacroContext(charName: 'Synthetic'),
          variables: resolver,
        ),
        'before {{setvar::name::changed}} after',
      );
    });
  });
}

final class _RuntimePort implements RuntimeVariablePort {
  final scripts = <String, Map<String, Object?>>{
    'one': {'local': 1, 'name': 'script'},
  };
  final extensions = <String, Map<String, Object?>>{
    'ext-one': {'secret': false},
  };

  @override
  Map<String, Object?> readScript(String instanceId) =>
      Map.of(scripts[instanceId] ?? const {});

  @override
  bool replaceScript(String instanceId, Map<String, Object?> values) {
    scripts[instanceId] = Map.of(values);
    return true;
  }

  @override
  Map<String, Object?> readExtension(String instanceId) =>
      Map.of(extensions[instanceId] ?? const {});

  @override
  bool replaceExtension(String instanceId, Map<String, Object?> values) {
    extensions[instanceId] = Map.of(values);
    return true;
  }
}

Map<String, Object?> _nested(int depth) {
  Object? value = 'leaf';
  for (var index = 0; index < depth; index++) {
    value = {'child': value};
  }
  return value! as Map<String, Object?>;
}

final class _ThrowingWriter implements VariableWritePort {
  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) => throw const ChatSessionFailure(ChatSessionFailureKind.save);
}

final class _BlockingWriter implements VariableWritePort {
  final _completion = Completer<void>();
  final expectedRevisions = <int>[];

  void release() => _completion.complete();

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) async {
    expectedRevisions.add(expectedRevision);
    await _completion.future;
    return expectedRevision + 1;
  }
}

final class _ReentrantWriter implements VariableWritePort {
  _ReentrantWriter(this.onWrite);

  final void Function() onWrite;

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) {
    onWrite();
    return Future.value(expectedRevision + 1);
  }
}

final class _CasWriter implements VariableWritePort {
  var revision = 0;

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) async {
    if (expectedRevision != revision) {
      return null;
    }
    return ++revision;
  }
}

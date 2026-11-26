// 验证变量宏的参数边界、嵌套副作用、只读模式、消息路径及未知宏保留行为。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_macro_resolver.dart';
import 'package:nyx/features/stories/domain/variables/variable_store.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';

final class _Writer implements VariableWritePort {
  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) async => expectedRevision + 1;
}

void main() {
  late VariableStore store;
  late VariableMacroResolver resolver;
  final chat = VariableAddress.chat('chat');
  final message = VariableAddress.message(
    chatId: 'chat',
    messageId: 'message',
    swipeId: 0,
  );
  final context = MacroContext(charName: 'Synthetic', userName: 'Reader');

  String expand(String source) => expandMacros(
    source,
    context,
    variables: resolver,
  );

  setUp(() {
    store = VariableStore(
      snapshot: VariableSnapshot(
        revision: 0,
        values: {
          chat: {'name': 'chat', 'macro': '{{user}}'},
          VariableAddress.global(): {'name': 'global'},
          message: {
            'literal.key': 'dot',
            r'back\slash': 'backslash',
            'items': [
              {'hp': 3, r'$private': 'hidden'},
            ],
            r'$secret': 'hidden',
          },
        },
      ),
      writer: _Writer(),
    );
    resolver = VariableMacroResolver(
      store: store,
      chatId: 'chat',
      message: message,
      allowWrites: true,
    );
  });

  test('keys are trimmed while assigned values keep whitespace and empty text', () {
    expect(expand('{{setvar:: key ::  value  }}{{getvar::key}}'), '  value  ');
    expect(store.get(chat, 'key'), '  value  ');
    expect(expand('{{setvar::empty::}}{{getvar::empty}}'), '');
    expect(store.values(chat).containsKey('empty'), isTrue);
    expect(expand('{{GETVAR:: name }}'), 'chat');
    expect(expand('{{getvar::absent}}'), '');
    expect(expand('{{getvar::absent::extra}}'), '{{getvar::absent::extra}}');
  });

  test('nested arguments run once and variable contents are not code', () {
    expect(expand('{{setvar::count::{{incvar::counter}}}}'), '');
    expect(store.get(chat, 'counter'), 1);
    expect(store.get(chat, 'count'), '1');
    expect(expand('{{getvar::macro}}'), '{{user}}');
    expect(expand('{{unknown::{{incvar::counter}}}}'), '{{unknown::2}}');
    expect(store.get(chat, 'counter'), 2);
    // A rejected outer write preserves the macro while expanding its argument once.
    expect(expand('{{setvar::::{{incvar::counter}}}}'), '{{setvar::::3}}');
    expect(store.get(chat, 'counter'), 3);
  });

  test('malformed arities preserve macros without nested writes', () {
    for (final source in [
      '{{getvar}}',
      '{{getvar::name::extra}}',
      '{{setvar::key}}',
      '{{setvar::key::{{incvar::counter}}::extra}}',
      '{{incvar::key::2}}',
      '{{getvar:: }}',
      '{{get_message_variable}}',
    ]) {
      expect(expand(source), source);
    }
    expect(store.pendingOperationCount, 0);
  });

  test('explicit escaped delimiters and unmatched braces do not mutate', () {
    expect(expand(r'\{\{setvar::name::changed\}\}'),
        '{{setvar::name::changed}}');
    expect(expand('{{setvar::name::changed'), '{{setvar::name::changed');
    expect(store.get(chat, 'name'), 'chat');
    expect(store.pendingOperationCount, 0);
  });

  test('global writes do not leak into chat variables', () {
    expect(expand('{{setglobalvar::name::changed}}{{getglobalvar::name}}'),
        'changed');
    expect(expand('{{incglobalvar::score}} {{decglobalvar::score}}'), '1 0');
    expect(store.get(chat, 'name'), 'chat');
    expect(store.get(chat, 'score'), isNull);
  });

  test('message paths support dots, numeric brackets and escaped characters', () {
    expect(expand(r'{{get_message_variable::literal\.key}}'), 'dot');
    expect(expand(r'{{get_message_variable::back\\slash}}'), 'backslash');
    expect(expand('{{get_message_variable::items[0].hp}}'), '3');
    expect(expand('{{get_message_variable::items.0.hp}}'), '3');
    expect(expand('{{get_message_variable::items}}'), '[{"hp":3}]');
    expect(expand(r'{{get_message_variable::$secret}}'), '');
    expect(expand(r'{{get_message_variable::items[0].$private}}'), '');
    for (final path in ['items[-1]', 'items[]', 'items[0', 'items..hp', 'items.']) {
      expect(expand('{{get_message_variable::$path}}'), '');
    }
  });

  test('getvar uses literal keys and a missing message target keeps its macro', () {
    store.set(chat, 'literal.key', 'literal');
    expect(expand('{{getvar::literal.key}}'), 'literal');
    resolver = VariableMacroResolver(store: store, chatId: 'chat');
    expect(expand('{{get_message_variable::items}}'),
        '{{get_message_variable::items}}');
  });

  test('default read-only mode preserves writes including nested write calls', () {
    resolver = VariableMacroResolver(store: store, chatId: 'chat');
    for (final source in [
      '{{setvar::name::changed}}',
      '{{setglobalvar::name::changed}}',
      '{{incvar::name}}',
      '{{setvar::key::{{incvar::counter}}}}',
      '{{SETVAR::name::changed}}',
    ]) {
      expect(expand(source), source);
    }
    expect(store.pendingOperationCount, 0);
    expect(expand('{{getvar::name}}'), 'chat');
  });

  test('rejects a message target owned by another chat or of another scope', () {
    for (final target in [VariableAddress.chat('chat'), message]) {
      expect(
        () => VariableMacroResolver(
          store: store,
          chatId: 'another-chat',
          message: target,
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
    }
  });

  test('oversized macro inputs propagate the existing bounded failure', () {
    expect(
      () => expand('{{getvar::${'k' * (VariableValues.maxKeyLength + 1)}}}'),
      throwsA(isA<ChatSessionFailure>()),
    );
    expect(
      () => expand('{{setvar::key::${'x' * (VariableValues.maxStringLength + 1)}}}'),
      throwsA(isA<ChatSessionFailure>()),
    );
    expect(store.pendingOperationCount, 0);
  });
}

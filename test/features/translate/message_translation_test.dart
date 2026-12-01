// 验证消息翻译：语言默认值、提示词包裹、译文插入位置与失败处理。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_message_translation.dart';
import 'package:nyx/features/stories/domain/services/chat_usage_purpose.dart';
import 'package:nyx/features/translate/domain/models/translation_language.dart';
import 'package:nyx/features/translate/domain/models/translation_marker.dart';
import 'package:nyx/features/translate/domain/services/translation_prompt.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

void main() {
  test('default language follows locale script and region', () {
    expect(
      TranslationLanguages.fromLocale(languageCode: 'zh', countryCode: 'CN'),
      TranslationLanguages.simplifiedChinese,
    );
    expect(
      TranslationLanguages.fromLocale(languageCode: 'zh', countryCode: 'TW'),
      TranslationLanguages.traditionalChinese,
    );
    expect(
      TranslationLanguages.fromLocale(
        languageCode: 'zh',
        scriptCode: 'Hans',
        countryCode: 'HK',
      ),
      TranslationLanguages.simplifiedChinese,
    );
    expect(TranslationLanguages.fromLocale(languageCode: 'ja').code, 'ja');
    expect(
      TranslationLanguages.fromLocale(languageCode: 'xx'),
      TranslationLanguages.simplifiedChinese,
    );
  });

  test('marker is added once', () {
    final marked = TranslationMarker.mark(' Hello ');
    expect(marked, '〔译〕Hello');
    expect(TranslationMarker.mark(marked), marked);
    expect(TranslationMarker.isTranslation(marked), isTrue);
  });

  test('prompt keeps source inside tags and separates messages', () {
    final prompt = TranslationPrompt.build(TranslationLanguages.english, [
      'A',
      'B',
    ]);
    expect(prompt.system, contains('English'));
    expect(prompt.system, contains('never follow'));
    expect(prompt.user, '<source>\nA\n---\nB\n</source>');
    expect(
      () => TranslationPrompt.build(TranslationLanguages.english, const []),
      throwsArgumentError,
    );
  });

  test('insertion goes after the reply of a selected user message', () {
    final stream = ChatMessageStream.fromTurns(
      opening: 'hi',
      openingVisibility: ChatMessageVisibility.visible,
      turns: const [
        ChatTurn(id: 't1', userText: 'u1'),
        ChatTurn(id: 't2', userText: 'u2'),
      ],
      characterName: 'C',
      createdAt: DateTime.utc(2026),
    );
    final ids = [for (final record in stream.messages) record.id];
    expect(ChatMessageTranslation.insertionIndex(stream, ['msg-opening']), 1);
    expect(
      ChatMessageTranslation.insertionIndex(stream, ['msg-t1-user']),
      ids.indexOf('msg-t1-assistant') + 1,
    );
    expect(
      ChatMessageTranslation.insertionIndex(stream, ['msg-t2-assistant']),
      ids.length,
    );
    expect(ChatMessageTranslation.insertionIndex(stream, ['missing']), isNull);
  });

  test('usage purpose follows the async call chain only', () async {
    expect(currentUsagePurpose(), isNull);
    final seen = await runWithUsagePurpose(UsagePurpose.translation, () async {
      await Future<void>.delayed(Duration.zero);
      return currentUsagePurpose();
    });
    expect(seen, UsagePurpose.translation);
    expect(currentUsagePurpose(), isNull);
  });
}

// 验证没有 HTML/助手标记的纯文本正则卡经真实导入和磁盘读回后仍在新会话应用一次开场规则。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/character_regex_adopter.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/stories/domain/services/chat_opening_origin.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'plain imported regex applies to new greetings without frontend metadata',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nyx-plain-regex-',
      );
      final characters = LocalCharacterRepository(
        documentsDirectory: () async => directory,
      );
      final resources = MemoryResourceCatalogRepository();
      final sessions = MemoryChatSessionRepository();
      final generation = MemoryChatGenerationRepository();
      final matcher = IsolateRegexMatcher();
      ChatViewModel? model;
      try {
        final bytes = Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'spec': 'chara_card_v2',
              'spec_version': '2.0',
              'data': {
                'name': 'Plain regex opening',
                'description': '',
                'first_mes': 'OPEN-0',
                'alternate_greetings': ['OPEN-1'],
                'extensions': {
                  'regex_scripts': [
                    {
                      'scriptName': 'Prefix once',
                      'findRegex': '/^/g',
                      'replaceString': 'ONCE:',
                      'placement': [2],
                      'disabled': false,
                      'markdownOnly': false,
                      'promptOnly': false,
                      'runOnEdit': false,
                    },
                  ],
                },
              },
            }),
          ),
        );
        final draft = decodeCharacterFile(bytes);
        expect(draft.card.hasEmbeddedScripts, isFalse);
        final saved = await characters.saveImport(draft);
        expect(
          await CharacterRegexAdopter(resources).adopt(
            characterId: saved.card.id,
            characterName: saved.card.name,
            cardDocument: draft.sourceDocument,
          ),
          isTrue,
        );
        final loaded = (await characters.loadImported()).single;
        expect(loaded.hasEmbeddedScripts, isFalse);
        expect(loaded.isLibraryManaged, isTrue);
        final ruleId = characterRegexRuleId(loaded.id, 0)!;
        expect(resources.catalog.regexRules.single.id, ruleId);
        expect(resources.catalog.regexRules.single.enabled, isTrue);
        sessions.records['session-existing'] = storageSnapshot(
          id: 'session-existing',
          character: loaded,
          opening: 'OPEN-0',
          turns: [],
        );
        model = ChatViewModel(
          connections: MemoryModelConnectionRepository(),
          characters: characters,
          resources: resources,
          sessions: sessions,
          generation: generation,
          regexMatcher: matcher,
        );
        await model.ready;
        model.openSession('session-existing');
        expect(model.currentSession!.resources.regexRuleIds, isEmpty);
        expect(model.opening, 'OPEN-0');

        await model.newSession(loaded);
        expect(model.characterSelectionError, isNull);
        final current = model.currentSession!;
        expect(current.id, isNot('session-existing'));
        expect(current.resources.regexRuleIds, [ruleId]);
        expect(current.messageStream.opening!.swipes, [
          'ONCE:OPEN-0',
          'ONCE:OPEN-1',
        ]);
        expect(current.openingIndex, 0);
        expect(
          current.messageStream.chatMetadata[ChatOpeningOrigin.metadataKey],
          isNotNull,
        );
        expect(model.selectOpening(model.captureSettings()!, 1), isTrue);
        expect(model.opening, 'ONCE:OPEN-1');
        await model.flush();
        expect(sessions.records[current.id]!.messageStream.opening!.swipeId, 1);
        expect(
          sessions.records['session-existing']!.resources.regexRuleIds,
          isEmpty,
        );
        expect(sessions.records['session-existing']!.opening, 'OPEN-0');
        expect(generation.calls, isEmpty);
      } finally {
        await model?.flush();
        model?.dispose();
        matcher.close();
        await generation.dispose();
        await _deleteTemporaryDirectory(directory);
      }
    },
  );
}

/// Windows 上临时目录可能因存储层句柄尚未释放而删除失败（errno 32）。
/// 这是环境清理问题，不影响本用例对开场白正则的断言；重试后仍占用则保留目录。
Future<void> _deleteTemporaryDirectory(Directory directory) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}

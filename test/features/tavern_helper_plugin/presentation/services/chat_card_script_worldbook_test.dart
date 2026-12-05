// 验证角色卡世界书、MVU、开场白与本地存储的连续读写和失效边界。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/stories/data/repositories/sqlite_card_storage_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/services/chat_card_script_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_adapter.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../stories/data/repositories/sqlite_card_storage_repository_test.dart'
    show TestCardSqliteStore;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'prepares current catalog once and reads modern entries with a lease',
    () async {
      final f = await _fixture();
      expect(f.worldbookSnapshot['status'], 'unavailable');
      final pending = f.call('worldbook.get', {'name': 'Primary'});
      await Future.wait([
        f.host.prepareWorldbooks(),
        f.host.prepareWorldbooks(),
      ]);
      expect(f.resources.loads, 1);
      expect(f.worldbookSnapshot, {
        'status': 'ready',
        'names': ['Primary', 'Additional'],
        'character': {'primary': 'Primary', 'additional': <String>[]},
        'chat': {'status': 'ready', 'name': 'Additional'},
      });
      final entries = await pending as List;
      expect(entries.single, containsPair('uid', 42));
      expect(
        entries.single,
        containsPair('content', 'Actual selected content'),
      );
      expect(
        entries.single,
        containsPair('position', {
          'type': 'at_depth',
          'role': 'user',
          'depth': 3,
          'order': 100,
        }),
      );
      await expectLater(
        f.call('worldbook.get', {'name': 'Not selected'}),
        throwsStateError,
      );
      await expectLater(
        f.call('worldbook.get', {'name': 'Primary', 'global': true}),
        throwsStateError,
      );
      await expectLater(
        f.host.dispatch(
          'worldbook.get',
          {'name': 'Primary'},
          messageIndex: 0,
          documentId: 'unleased',
        ),
        throwsStateError,
      );
      expect(f.resources.saves, 0);
    },
  );

  test('孤女卡可分页读共享世界书和写会话 MVU、开场白，共享书保持原样', () async {
    const bookName = '孤女';
    const settings = ['难度·简单', '难度·标准', '难度·困难', '要素·冒险', '要素·悬疑'];
    const persona = '玩家 人设摘要';
    final form = '<Gui>${'x' * (35 * 1024)}</Gui>';
    final f = await _fixture(
      primary: Worldbook(
        id: 'primary',
        name: bookName,
        entries: [
          for (var i = 0; i < 71; i++)
            WorldbookEntry(
              id: 'orphan-$i',
              name: i < settings.length
                  ? settings[i]
                  : i == 5
                  ? persona
                  : '世界背景 $i',
              content: '原始条目 $i\n${'x' * 650}',
              enabled: i.isEven,
              compatibility: WorldbookEntryCompatibility(
                sourceKey: '${100 + i}',
              ),
            ),
        ],
      ),
      opening: form,
      openingVariables: const {
        'stat_data': {'世界': '初始'},
        'initialized': true,
      },
    );

    // 1. 同步世界书发现与 SillyTavern 会话上下文。
    await f.host.prepareWorldbooks();
    final snapshot = f.host.snapshot();
    final context = snapshot['context'] as Map;
    final name =
        ((context['worldbooks'] as Map)['character'] as Map)['primary']
            as String;
    expect(name, bookName);
    expect(context['chatId'], 'session-card');

    // 2. Mvu.getMvuData(message/latest) 读取桥接镜像中的选中候选。
    final message = (snapshot['messages'] as List).single as Map;
    final swipeId = message['swipe_id'] as int;
    final openingVars =
        (message['swipes_data'] as List)[swipeId] as Map<String, Object?>;
    expect(openingVars, {
      'stat_data': {'世界': '初始'},
      'initialized': true,
    });
    expect((message['swipes'] as List).single, form);

    // 3. applySettings 分页读取完整书，再修改五个条目。
    final first = await _readPages(f, name, 71);
    expect(first.pageSizes, [64, 7]);
    final toggled = [
      for (final entry in first.entries)
        if (settings.contains(entry['name']))
          {...entry, 'enabled': !(entry['enabled'] as bool)}
        else
          entry,
    ];
    await _rejectSharedReplace(f, name, toggled);
    expect(f.resourceChanges, 0);
    expect(f.worldbookSnapshot['status'], 'ready');

    // 4. 写入被拒绝，分页修订和条目均保持不变。
    final second = await _readPages(f, name, 71);
    expect(second.revision, first.revision);
    expect(second.entries, first.entries);
    const personaText = '姓名：林霜\n身份：城镇的见习医师';
    final revised = [
      for (final entry in second.entries)
        if (entry['name'] == persona)
          {...entry, 'content': personaText}
        else
          entry,
    ];
    await _rejectSharedReplace(f, name, revised);
    final third = await _readPages(f, name, 71);
    expect(third.revision, first.revision);
    expect(third.entries, first.entries);
    expect(f.resources.saves, 0);
    expect(f.resourceChanges, 0);

    // 5. Mvu.replaceMvuData(message/latest) 经 vars.set 和 flush 保存。
    final nextVars = {
      ...openingVars,
      'stat_data': {'世界': '冒险', '人设': personaText},
    };
    final varsAck = await f.call('vars.set', {
      'opId': 'rvr-vars',
      'expectedRevision': snapshot['revision'],
      'target': {'type': 'message', 'message_id': 0, 'swipe_id': swipeId},
      'variables': nextVars,
    }) as Map;
    final varsRevision = (snapshot['revision'] as int) + 1;
    expect(varsAck, {'revision': varsRevision});
    expect(await f.call('state.flush', {'revision': varsRevision}), varsAck);
    final savedVars = f.sessions.records['session-card']!;
    expect(savedVars.revision, varsRevision);
    expect(savedVars.messageStream.messages.single.variables.single, nextVars);
    expect(savedVars.opening, form);

    // 6. setChatMessages(message 0, refresh:all) 保留同一候选的 MVU。
    const opening = '暮色中，林霜推开了旅店的门。';
    final chatAck = await f.call('chat.set', {
      'opId': 'rvr-opening',
      'expectedRevision': varsAck['revision'],
      'messages': [
        {'message_id': 0, 'message': opening},
      ],
      'options': {'refresh': 'all'},
    });
    expect(chatAck, {'revision': varsRevision + 1});
    final saved = f.sessions.records['session-card']!;
    expect(saved.revision, varsRevision + 1);
    expect(saved.opening, opening);
    expect(saved.messageStream.openingMessageId, 'msg-opening');
    expect(saved.messageStream.messages.single.id, 'msg-opening');
    expect(saved.messageStream.messages.single.swipes.single, opening);
    expect(saved.messageStream.messages.single.variables.single, nextVars);
    expect(f.model.opening, opening);
    expect(f.sessions.guardedWrites, 2);
    expect(f.resourceChanges, 0);
    expect(f.worldbookSnapshot['status'], 'ready');
    expect(f.generation.calls, isEmpty);
  });

  for (final existing in [false, true]) {
    test(
      'P5 saveLore：可读 86 条共享世界书，拒绝${existing ? '按 UID 更新' : '新增词条'}',
      () async {
        const target = '玩家存档';
        const content = '玩家取得了黄昏城的通行证。\n进度：3/5';
        const uid = 143;
        final f = await _fixture(
          primary: Worldbook(
            id: 'primary',
            name: 'P55',
            entries: [
              for (var i = 0; i < 86; i++)
                WorldbookEntry(
                  id: 'p5-$i',
                  name: existing && i + 100 == uid ? target : 'P5 条目 $i',
                  keys: ['关键字$i'],
                  content: '${'x' * 2690}\n${i == 0 ? '界' * 6000 : i}',
                  enabled: i.isEven,
                  order: 200 + i,
                  depth: 2,
                  compatibility: WorldbookEntryCompatibility(
                    sourceKey: '${100 + i}',
                  ),
                ),
            ],
          ),
        );
        await f.host.prepareWorldbooks();
        final character = f.worldbookSnapshot['character'] as Map;
        final name = character['primary'] as String;
        expect(name, 'P55');
        final entries =
            await f.call('worldbook.entries', {'name': name}) as List;
        expect(entries, hasLength(86));
        expect(
          entries.first,
          allOf(containsPair('comment', 'P5 条目 0'), containsPair('uid', 100)),
        );
        final found = entries
            .cast<Map>()
            .where((entry) => entry['comment'] == target)
            .firstOrNull;
        expect(found?['uid'], existing ? uid : null);

        final original = await _readPages(f, name, 86);
        final change = <String, Object?>{
          'name': target,
          'content': content,
          'keys': ['通行证', '黄昏城'],
          'type': 'constant',
          'enabled': true,
          'position': {'type': 'after_character_definition'},
        };
        final newUid =
            original.entries
                .map((entry) => entry['uid'] as int)
                .reduce((a, b) => a > b ? a : b) +
            1;
        final updated = [
          for (final entry in original.entries)
            if (entry['uid'] == found?['uid']) {...entry, ...change} else entry,
          if (found == null) {'uid': newUid, 'comment': target, ...change},
        ];
        // 旧接口读与现代全量写都覆盖近 245KB 的有效负载；
        // 最长词条特意将现代全量写推过内核旧上限。
        expect(utf8.encode(jsonEncode(entries)).length, greaterThan(240000));
        expect(
          utf8.encode(jsonEncode(updated.map(_compact).toList())).length,
          greaterThan(TavernProtocol.maxBytes),
        );
        await _rejectSharedReplace(f, name, updated);
        final actual = await _readPages(f, name, 86);
        expect(actual.revision, original.revision);
        expect(actual.entries, original.entries);
        expect(f.resources.saves, 0);
        expect(f.resourceChanges, 0);
      },
    );
  }

  test('storage.set 等待持久化后发布并跨宿主恢复大字符串和 JSON', () async {
    final store = TestCardSqliteStore();
    final gate = Completer<void>();
    store.writeGate = gate.future;
    final f = await _fixture(
      storage: SqliteCardStorageRepository(store: store),
    );
    final value = '${'x' * 70000}\r\n{"角色":"孤女","data":[1,2]}\n';
    final write = f.setStorage('profile', value, revision: 0);
    final next = f.setStorage('last_page', '{"page":2}', revision: 1);
    await store.writeEntered.future;
    expect(f.host.snapshot()['localStorage'], isEmpty);
    gate.complete();
    expect(await write, {'ok': true, 'revision': 1});
    expect(await next, {'ok': true, 'revision': 2});
    final expected = {'profile': value, 'last_page': '{"page":2}'};
    expect(f.host.snapshot()['localStorage'], expected);
    final restored = f.newHost(SqliteCardStorageRepository(store: store));
    addTearDown(restored.dispose);
    await restored.prepareStorage();
    expect(restored.snapshot()['localStorage'], expected);
    final state = restored.snapshot()['localStorageState'] as Map;
    expect(state['epoch'], isNot(f.storageEpoch));
    expect(state['revision'], 0);
    await expectLater(
      restored.dispatchTrusted(
        'storage.clear',
        {'expectedEpoch': f.storageEpoch, 'expectedRevision': 0},
        request: f.request,
      ),
      _state('stale'),
    );
    expect(restored.snapshot()['localStorage'], expected);
  });

  test('预加载期间共享写入立即拒绝，完成后仍可读取原书', () async {
    final f = await _fixture();
    final gate = Completer<ResourceCatalogSnapshot>();
    f.resources.loadBarrier = gate.future;
    final preparing = f.host.prepareWorldbooks();
    await expectLater(
      f.call('worldbook.replace', {
        'name': 'Primary',
        'entries': [
          {'uid': 42, 'enabled': false},
        ],
      }),
      _state('unavailable'),
    );
    final legacy = f.call('worldbook.entries', {'name': 'Primary'});
    await Future<void>(() {});
    expect(f.resources.loads, 1);
    expect(f.resources.saves, 0);
    f.resources.loadBarrier = null;
    gate.complete(f.resources.catalog);
    await preparing;
    expect(await legacy, hasLength(1));
    expect(
      (await _readPages(f, 'Primary', 1)).entries.single['enabled'],
      isTrue,
    );
    expect(f.resources.saves, 0);
    expect(f.resourceChanges, 0);
  });

  test('脚本伪造批准不能写共享书，外部真实目录变化仍撤销旧视图', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    await expectLater(
      f.call('worldbook.replace', {
        'name': 'Primary',
        'approval': {'confirmedSharedMutation': true},
        'entries': [
          {'uid': 42, 'enabled': false},
        ],
      }),
      _state('unavailable'),
    );
    expect(f.resources.saves, 0);
    await f.resources.create(
      Worldbook(id: 'external', name: 'External', entries: []),
    );
    await Future<void>(() {});
    expect(f.resourceChanges, 1);
    expect(f.worldbookSnapshot['status'], 'unavailable');
    await expectLater(
      f.call('worldbook.entries', {'name': 'Primary'}),
      _state('stale'),
    );
  });

  test('storage.set 保存失败后锁定队列，只有重新载入持久表才恢复', () async {
    final store = TestCardSqliteStore()..failWrite = true;
    final repo = SqliteCardStorageRepository(store: store);
    final f = await _fixture(storage: repo);
    final failed = expectLater(
      f.setStorage('failed', 'x', revision: 0),
      _state('unavailable'),
    );
    final queued = expectLater(
      f.setStorage('queued', 'y', revision: 1),
      _state('storage_needs_reset'),
    );
    await Future.wait([failed, queued]);
    expect(f.host.snapshot()['localStorage'], isEmpty);
    expect(f.storageState['needsReset'], isTrue);
    store.failWrite = false;
    await expectLater(
      f.setStorage('saved', 'y', revision: 0),
      _state('storage_needs_reset'),
    );
    expect(await f.resetStorage(), {
      'entries': <String, String>{},
      'revision': 1,
      'ready': true,
      'needsReset': false,
    });
    expect(await f.setStorage('saved', 'y', revision: 1), {
      'ok': true,
      'revision': 2,
    });
    expect(await repo.readAll('session-card'), {'saved': 'y'});
    expect(f.host.snapshot()['localStorage'], {'saved': 'y'});
  });

  test('撤销后的写入不更新镜像，重置读取已经提交的实际值', () async {
    final store = TestCardSqliteStore();
    final gate = Completer<void>();
    store.writeGate = gate.future;
    final repo = SqliteCardStorageRepository(store: store);
    final f = await _fixture(storage: repo);
    final failed = expectLater(
      f.setStorage('committed', 'value', revision: 0),
      _state('unavailable'),
    );
    await store.writeEntered.future;
    f.current = false;
    gate.complete();
    await failed;
    f.current = true;
    expect(f.storageState['needsReset'], isTrue);
    expect(f.host.snapshot()['localStorage'], isEmpty);
    expect(await f.resetStorage(), containsPair('entries', {
      'committed': 'value',
    }));
  });

  test('首读和重置都失败时不能把持久表判为空，读取恢复后才开放写入', () async {
    final original = SqliteCardStorageRepository(store: TestCardSqliteStore());
    await original.setItem('session-card', 'keep', 'saved');
    final repo = _ReadFailingStorage(original);
    final f = await _fixture(storage: repo);
    await f.host.prepareStorage();
    expect(f.storageState['ready'], isFalse);
    await expectLater(f.resetStorage(), _state('unavailable'));
    await expectLater(
      f.setStorage('new', 'x', revision: 0),
      _state('storage_needs_reset'),
    );
    expect(await original.readAll('session-card'), {'keep': 'saved'});
    repo.failRead = false;
    expect(await f.resetStorage(), containsPair('entries', {'keep': 'saved'}));
    expect(f.storageState['ready'], isTrue);
    expect(f.storageState['needsReset'], isFalse);
  });

  test('关闭先撤销权限，等待在途存储，拒绝队列中的未开始写', () async {
    final gate = Completer<void>();
    final store = TestCardSqliteStore()..writeGate = gate.future;
    final repo = SqliteCardStorageRepository(store: store);
    final f = await _fixture(storage: repo);
    final inFlight = expectLater(
      f.setStorage('in-flight', 'value', revision: 0),
      _state('unavailable'),
    );
    await store.writeEntered.future;
    final queued = expectLater(
      f.setStorage('queued', 'value', revision: 1),
      _state('unavailable'),
    );
    var drained = false;
    final closing = f.host.close().then<void>((_) {
      drained = true;
    });
    await Future<void>(() {});
    expect(drained, isFalse);
    gate.complete();
    await Future.wait([inFlight, queued, closing]);
    expect(drained, isTrue);
    expect(await repo.readAll('session-card'), {'in-flight': 'value'});
  });

  test('modern page wire preserves legacy array and rejects invalid continuation fields', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    final page =
        await f.call('worldbook.get', {'name': 'Primary', 'offset': 0}) as Map;
    expect(page.keys.toSet(), {'entries', 'nextOffset', 'total', 'revision'});
    expect((page['entries'] as List).single, containsPair('uid', 42));
    expect(page['nextOffset'], isNull);
    expect(page['total'], 1);
    expect(page['revision'], isA<String>());
    expect(await f.call('worldbook.get', {'name': 'Primary'}), isA<List>());
    for (final params in <Map<String, Object?>>[
      {'name': 'Primary', 'offset': 0.5},
      {'name': 'Primary', 'offset': -1},
      {'name': 'Primary', 'offset': 1001},
      {'name': 'Primary', 'offset': 1},
      {'name': 'Primary', 'offset': 0, 'revision': null},
      {'name': 'Primary', 'offset': 0, 'revision': 1},
      {'name': 'Primary', 'revision': page['revision']},
      {'name': 'Primary', 'offset': 0, 'extra': true},
      {'name': 'Additional', 'offset': 0, 'revision': page['revision']},
    ]) {
      await expectLater(f.call('worldbook.get', params), throwsStateError);
    }
    final pending = f.call('worldbook.get', {
      'name': 'Primary',
      'offset': 0,
      'revision': page['revision'],
    });
    final rejected = expectLater(pending, throwsStateError);
    f.resources.notifyChanged();
    await rejected;
  });

  test('failed prepare leaves the regular card snapshot available', () async {
    final f = await _fixture();
    f.resources.failLoad = true;
    await f.host.prepareWorldbooks();
    expect(f.worldbookSnapshot['status'], 'unavailable');
    expect(f.host.snapshot()['messages'], isNotEmpty);
    await expectLater(
      f.call('worldbook.get', {'name': 'Primary'}),
      throwsStateError,
    );
  });

  test(
    'late completion after preparation deadline cannot install discovery',
    () async {
      final f = await _fixture();
      final gate = Completer<ResourceCatalogSnapshot>();
      f.resources.loadBarrier = gate.future;
      await f.host.prepareWorldbooks(
        timeout: const Duration(milliseconds: 10),
      );
      gate.complete(f.resources.catalog);
      await Future<void>(() {});
      expect(f.worldbookSnapshot['status'], 'unavailable');
      await expectLater(
        f.call('worldbook.get', {'name': 'Primary'}),
        throwsStateError,
      );
    },
  );

  for (final change in ['catalog', 'selection']) {
    test('$change invalidates the prepared scope permanently', () async {
      final f = await _fixture();
      await f.host.prepareWorldbooks();
      expect(f.worldbookSnapshot['status'], 'ready');
      switch (change) {
        case 'catalog':
          f.resources.notifyChanged();
        case 'selection':
          expect(
            f.model.setResources(
              f.model.captureSettings()!,
              const ChatResourceSelection.empty(),
            ),
            isTrue,
          );
      }
      await Future<void>.delayed(Duration.zero);
      expect(f.resourceChanges, 1);
      expect(f.worldbookSnapshot['status'], 'unavailable');
      await f.host.prepareWorldbooks();
      await expectLater(
        f.call('worldbook.get', {'name': 'Primary'}),
        throwsStateError,
      );
      expect(f.resources.loads, 1);
    });
  }

  test('settings update keeps prepared books and page revision while publishing current session settings', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    final discovery = f.worldbookSnapshot;
    final first = await f.call('worldbook.get', {
      'name': 'Primary',
      'offset': 0,
    }) as Map;
    final revision = f.model.currentSession!.revision;
    final other = f.sessions.records['session-other']!;
    final settings = ChatWorldbookSettings(
      scanDepth: 7,
      characterBudget: 4000,
      includeNames: false,
    );
    expect(
      f.model.setWorldbookSettings(f.model.captureSettings()!, settings),
      isTrue,
    );
    await f.model.flush();
    await Future<void>.delayed(Duration.zero);

    expect(f.resourceChanges, 0);
    expect(f.worldbookSnapshot, discovery);
    await f.host.prepareWorldbooks();
    expect(await f.call('worldbook.get', {
      'name': 'Primary',
      'offset': 0,
      'revision': first['revision'],
    }), first);
    expect(f.resources.loads, 1);
    expect(f.resources.saves, 0);
    expect(f.model.currentSession!.revision, revision + 1);
    expect(f.sessions.records['session-card']!.worldbookSettings, settings);
    expect(f.sessions.records['session-other'], same(other));
    final wire = await f.call('worldbook.settings', {}) as Map;
    expect(wire['scan_depth'], 7);
    expect(wire['include_names'], isFalse);
    expect(wire['nyx_character_budget'], 4000);
    expect((f.host.snapshot()['context'] as Map)['worldbookSettings'], wire);
  });

  test('catalog invalidation withdraws an in-flight modern result', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    final result = f.call('worldbook.get', {'name': 'Primary'});
    final rejected = expectLater(result, throwsStateError);
    f.resources.notifyChanged();
    await rejected;
    expect(f.worldbookSnapshot['status'], 'unavailable');
  });

  test(
    'catalog changes during preparation prevent even late success',
    () async {
      final f = await _fixture();
      final gate = Completer<ResourceCatalogSnapshot>();
      f.resources.loadBarrier = gate.future;
      final prepared = f.host.prepareWorldbooks();
      f.resources.notifyChanged();
      gate.complete(f.resources.catalog);
      await prepared;
      expect(f.resourceChanges, 1);
      expect(f.worldbookSnapshot['status'], 'unavailable');
    },
  );

  test('disposed host stops observing catalog and cannot be revived', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    f.host.dispose();
    f.resources.notifyChanged();
    await Future<void>.delayed(Duration.zero);
    expect(f.resourceChanges, 0);
    expect(f.host.snapshot, throwsStateError);
    await expectLater(
      f.call('worldbook.get', {'name': 'Primary'}),
      throwsStateError,
    );
  });

  test('legacy flat DTO uses real selected entries and imported UID', () async {
    final f = await _fixture();
    final result = await f.call('worldbook.entries', {
      'name': 'Primary',
      'options': {},
    }) as List;
    final entry = result.single as Map;
    expect(entry['uid'], 42);
    expect(entry['comment'], 'Greeting');
    expect(entry['content'], 'Actual selected content');
    expect(entry['type'], 'selective');
    expect(entry['position'], 'at_depth_as_user');
    expect(entry['depth'], 3);
    expect(entry['keys'], ['hello']);
    expect(entry['filters'], ['friend']);
    expect(entry['logic'], 'and_all');
    expect(entry['case_sensitive'], 'same_as_global');
    expect(entry.containsKey('strategy'), isFalse);
    expect(f.resources.lastCharacter, 'synthetic-character');
    expect(f.resources.lastPreset, 'selected-preset');
    expect(f.resources.lastDefault, isFalse);
    expect(f.resources.saves, 0);
    expect(f.generation.calls, isEmpty);
    expect(
      await f.call('worldbook.entries', {
        'name': 'Primary',
        'options': <Object?, Object?>{
          'filter': <Object?, Object?>{'enabled': false},
        },
      }),
      isEmpty,
    );
  });

  test('character lookup exposes only current selected primary and additional books', () async {
    final f = await _fixture();
    expect(await f.call('worldbook.character', {'options': {}}), {
      'primary': 'Primary',
      'additional': ['Additional'],
    });
    await expectLater(
      f.call('worldbook.character', {
        'options': {'name': 'Other'},
      }),
      throwsStateError,
    );
    await expectLater(
      f.call('worldbook.entries', {'name': 'Not selected'}),
      throwsStateError,
    );
    await expectLater(
      f.call('worldbook.entries', {'name': 'Missing'}),
      throwsStateError,
    );
    final session = f.model.currentSession!;
    session.resources = ChatResourceSelection();
    expect(await f.call('worldbook.character', {}), {
      'primary': null,
      'additional': [],
    });
    await expectLater(
      f.call('worldbook.entries', {'name': 'Primary'}),
      throwsStateError,
    );
  });

  test(
    'settings state separates fixed compatibility modes from session fields and UTF16 budget',
    () async {
      final f = await _fixture();
      f.model.currentSession!.worldbookSettings = ChatWorldbookSettings(
        scanDepth: 7,
        characterBudget: 4000,
        includeNames: false,
      );
      final settings = await f.call('worldbook.settings', {}) as Map;
      // 固定模式不把选中角色书伪装成全局选书，字符预算也不映射为词元上限。
      expect(settings, {
        'selected_global_lorebooks': <String>[],
        'context_percentage': 100,
        'budget_cap': 0,
        'max_recursion_steps': 0,
        'insertion_strategy': 'character_first',
        'use_group_scoring': false,
        'overflow_alert': false,
        'scan_depth': 7,
        'include_names': false,
        'min_activations': 0,
        'max_depth': 0,
        'recursive': true,
        'case_sensitive': false,
        'match_whole_words': false,
        'nyx_scope': 'session',
        'nyx_character_budget': 4000,
      });
      expect(
        f.model.currentSession!.worldbookSettings.effective.tokenEstimator('界😀'),
        3,
      );
      expect((f.host.snapshot()['context'] as Map)['worldbookSettings'], settings);
      await expectLater(
        f.call('worldbook.settings', {'global': true}),
        throwsStateError,
      );
    },
  );

  for (final change in ['authorization', 'renderer', 'selection', 'session']) {
    test('read rejects $change changes while resource IO is pending', () async {
      final f = await _fixture();
      final gate = Completer<ResourceCatalogSnapshot>();
      f.resources.loadBarrier = gate.future;
      final pending = f.call('worldbook.entries', {'name': 'Primary'});
      final rejected = expectLater(pending, throwsStateError);
      switch (change) {
        case 'authorization':
          f.authorized = false;
        case 'renderer':
          f.current = false;
        case 'selection':
          f.model.currentSession!.resources =
              const ChatResourceSelection.empty();
        case 'session':
          f.model.openSession('session-other');
      }
      gate.complete(f.resources.catalog);
      await rejected;
      expect(f.resources.saves, 0);
    });
  }

  test(
    'missing entries, ambiguity and mutation methods are unavailable',
    () async {
      final f = await _fixture();
      final duplicate = Worldbook(
        id: 'duplicate',
        name: 'Primary',
        entries: [],
      );
      f.resources.catalog = ResourceCatalogSnapshot(
        worldbooks: [...f.resources.catalog.worldbooks, duplicate],
      );
      f.model.currentSession!.resources = ChatResourceSelection(
        characterWorldbookId: 'primary',
        worldbookIds: ['duplicate'],
      );
      await expectLater(
        f.call('worldbook.entries', {'name': 'Primary'}),
        throwsStateError,
      );
      await expectLater(f.call('worldbook.set', {}), throwsStateError);
      f.resources.failLoad = true;
      await expectLater(f.call('worldbook.character', {}), throwsStateError);
      expect(f.resources.saves, 0);
    },
  );
}

Matcher _state(String code) =>
    throwsA(isA<StateError>().having((error) => error.message, 'code', code));

// 对照桥接层 compactWorldbookEntry 的写入字段；读回则使用完整现代 DTO。
Map<String, Object?> _compact(Map<String, Object?> entry) {
  final strategy = entry['strategy'] as Map?;
  return {
    for (final key in [
      'uid',
      'name',
      'comment',
      'content',
      'enabled',
      'position',
      'depth',
      'order',
    ])
      if (entry.containsKey(key)) key: entry[key],
    'keys': entry['keys'] ?? strategy?['keys'],
    'type': entry['type'] ?? strategy?['type'],
  };
}

Future<void> _rejectSharedReplace(
  _Fixture fixture,
  String name,
  List<Map<String, Object?>> entries,
) async {
  await expectLater(
    fixture.call('worldbook.replace', {
      'name': name,
      'entries': entries.map(_compact).toList(),
    }),
    _state('unavailable'),
  );
}

Future<
  ({List<Map<String, Object?>> entries, String revision, List<int> pageSizes})
>
_readPages(_Fixture fixture, String name, int count) async {
  final entries = <Map<String, Object?>>[];
  final pageSizes = <int>[];
  int? offset = 0;
  String? revision;
  while (offset != null) {
    final result = await fixture.call('worldbook.get', {
      'name': name,
      'offset': offset,
      'revision': ?revision,
    }) as Map;
    revision ??= result['revision'] as String;
    expect(result['revision'], revision);
    expect(result['total'], count);
    final page = (result['entries'] as List).cast<Map<String, Object?>>();
    expect(page.length, inInclusiveRange(1, 64));
    entries.addAll(page);
    pageSizes.add(page.length);
    offset = result['nextOffset'] as int?;
    if (offset != null) {
      expect(offset, entries.length);
      expect(offset, lessThan(count));
    }
  }
  expect(entries, hasLength(count));
  expect(entries.map((entry) => entry['uid']).toSet(), hasLength(count));
  return (entries: entries, revision: revision!, pageSizes: pageSizes);
}

Future<_Fixture> _fixture({
  Worldbook? primary,
  String? opening,
  Map<String, Object?>? openingVariables,
  CardStorageRepository? storage,
}) async {
  final resources = _Catalog(
    ResourceCatalogSnapshot(
      revision: 1,
      worldbooks: [
        (primary ??
                Worldbook(
                  id: 'primary',
                  name: 'Primary',
                  entries: [
                    WorldbookEntry(
                      id: 'greeting',
                      name: 'Greeting',
                      content: 'Actual selected content',
                      keys: ['hello'],
                      secondaryKeys: ['friend'],
                      logic: WorldbookKeyLogic.andAll,
                      position: WorldbookPosition.atDepth,
                      role: PromptRole.user,
                      depth: 3,
                      compatibility: WorldbookEntryCompatibility(
                        sourceKey: '42',
                      ),
                    ),
                  ],
                ))
            .withRevision(1),
        Worldbook(
          id: 'additional',
          name: 'Additional',
          entries: [],
          revision: 1,
        ),
        Worldbook(
          id: 'unselected',
          name: 'Not selected',
          entries: [],
          revision: 1,
        ),
      ],
    ),
  );
  final sessions = _GuardedSessions();
  var snapshot = storageSnapshot(
    id: 'session-card',
    opening: opening,
    turns: [],
  );
  if (openingVariables != null) {
    final stream = snapshot.messageStream;
    final record = stream.opening!;
    snapshot = snapshot.copyWith(
      messageStream: stream.copyWith(
        messages: [
          ChatMessageRecord(
            id: record.id,
            role: record.role,
            name: record.name,
            hidden: record.hidden,
            mes: record.mes,
            createdAt: record.createdAt,
            variables: [openingVariables],
          ),
        ],
      ),
    );
  }
  sessions.records['session-card'] = snapshot;
  sessions.records['session-other'] = storageSnapshot(id: 'session-other');
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: sessions,
    resources: resources,
  );
  await model.ready;
  model.openSession('session-card');
  model.currentSession!.resources = ChatResourceSelection(
    presetMode: ChatPresetMode.selected,
    presetId: 'selected-preset',
    characterWorldbookId: 'primary',
    worldbookIds: ['additional'],
  );
  final fixture = _Fixture(model, resources, generation, sessions, storage);
  addTearDown(() async {
    await fixture.host.close();
    await model.flush();
    model.dispose();
    await generation.dispose();
  });
  return fixture;
}

final class _Fixture {
  _Fixture(
    this.model,
    this.resources,
    this.generation,
    this.sessions,
    CardStorageRepository? storage,
  ) {
    host = newHost(storage);
    request = ChatCardScriptRequestContext(
      messageIndex: 0,
      documentId: 'opening-document',
      isCurrent: () => current,
      deadline: DateTime.now().add(const Duration(seconds: 30)),
      revoked: Completer<void>().future,
    );
  }
  ChatCardScriptHost newHost(CardStorageRepository? storage) =>
      ChatCardScriptHost(
        chat: ChatCardSessionAdapter(model),
        isCurrent: () => true,
        isAuthorized: () => authorized,
        onResourcesChanged: () => resourceChanges++,
        storageRepository: storage,
      );
  final ChatViewModel model;
  final _Catalog resources;
  final MemoryChatGenerationRepository generation;
  final _GuardedSessions sessions;
  late final ChatCardScriptHost host;
  late final ChatCardScriptRequestContext request;
  bool authorized = true;
  bool current = true;
  int resourceChanges = 0;
  Map get worldbookSnapshot =>
      (host.snapshot()['context'] as Map)['worldbooks'] as Map;
  Map get storageState => host.snapshot()['localStorageState'] as Map;
  int get storageEpoch => storageState['epoch'] as int;
  Future<Object?> setStorage(String key, String value, {required int revision}) =>
      call('storage.set', {
        'key': key,
        'value': value,
        'expectedEpoch': storageEpoch,
        'expectedRevision': revision,
      });
  Future<Object?> resetStorage() =>
      call('storage.reset', {'expectedEpoch': storageEpoch});
  Future<Object?> call(String method, Map<String, Object?> params) =>
      host.dispatchTrusted(method, params, request: request);
}

final class _Catalog extends MemoryResourceCatalogRepository {
  _Catalog(super.catalog);
  String? lastCharacter;
  String? lastPreset;
  bool? lastDefault;
  @override
  Future<ResourceCatalogSnapshot> loadForCharacter({
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) {
    lastCharacter = characterId;
    lastPreset = presetId;
    lastDefault = useDefaultPreset;
    return load();
  }
}

final class _ReadFailingStorage implements CardStorageRepository {
  _ReadFailingStorage(this.delegate);

  final CardStorageRepository delegate;
  bool failRead = true;

  @override
  Future<Map<String, String>> readAll(String sessionId) async {
    if (failRead) throw StateError('unavailable');
    return delegate.readAll(sessionId);
  }

  @override
  Future<void> setItem(String sessionId, String key, String value) =>
      delegate.setItem(sessionId, key, value);

  @override
  Future<void> removeItem(String sessionId, String key) =>
      delegate.removeItem(sessionId, key);

  @override
  Future<void> clear(String sessionId) => delegate.clear(sessionId);
}

final class _GuardedSessions
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  final _memory = MemoryChatSessionRepository();
  Map<String, ChatSessionSnapshot> get records => _memory.records;
  int guardedWrites = 0;

  @override
  Future<ChatSessionsLoadResult> loadAll() => _memory.loadAll();

  @override
  Future<void> save(ChatSessionSnapshot snapshot) => _memory.save(snapshot);

  @override
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || records[snapshot.id]?.revision != expectedRevision) {
      return false;
    }
    records[snapshot.id] = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(snapshot),
      fileId: snapshot.id,
      recoverInterrupted: false,
    );
    guardedWrites++;
    return true;
  }
}

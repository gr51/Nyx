// 检查智能导入取消、预览保留、原子保存、重复确认和销毁后的迟到结果。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/data/services/character_resource_adopter.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_parser.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_resource_preparer.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_preview.dart';
import 'package:nyx/features/smart_import/presentation/view_models/smart_import_view_model.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_character_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

final class _DelayedCatalog extends MemoryResourceCatalogRepository {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ResourceCatalogSnapshot> append(List<CatalogResource> drafts,
      {required int expectedRevision}) async {
    entered.complete();
    await release.future;
    return super.append(drafts, expectedRevision: expectedRevision);
  }
}

void main() {
  late MemoryCharacterRepository characters;
  late MemoryResourceCatalogRepository catalog;
  LocalFile? selected;
  var picks = 0;
  setUp(() {
    characters = MemoryCharacterRepository();
    catalog = MemoryResourceCatalogRepository();
    selected = (name: '角色.json', bytes: cardDocument());
    picks = 0;
  });

  SmartImportViewModel create({
    PickLocalFile? pick,
    InspectSmartImport? inspect,
    PrepareSmartImport? prepare,
    AdoptSmartImportCharacter? adopt,
  }) => SmartImportViewModel(
    pickFile: pick ?? ({required extensions, required maxBytes}) async {
      picks++;
      expect(extensions, containsAll(['png', 'json', 'jsonl', 'charx', 'zip']));
      return selected;
    },
    inspect: inspect ?? (file) async => parseSmartImport(file.bytes, fileName: file.name),
    prepareResources: prepare ?? (preview, current) async =>
        prepareSmartImportResources(preview, current),
    characters: characters,
    catalog: catalog,
    adoptCharacter: adopt ?? CharacterResourceAdopter(catalog).adopt,
  );

  test('初始取消不失败，取消和识别失败都保留上一次预览', () async {
    final model = create();
    addTearDown(model.dispose);
    selected = null;
    await model.pick();
    expect(model.phase, SmartImportPhase.idle);
    expect(model.error, isNull);
    expect(await model.confirm(), false);
    selected = (name: '角色.json', bytes: cardDocument());
    await model.pick();
    final preview = model.preview;
    selected = null;
    await model.pick();
    expect(model.preview, same(preview));
    expect(model.phase, SmartImportPhase.ready);
    selected = (name: '未知.tpg', bytes: Uint8List.fromList([1, 2, 3]));
    await model.pick();
    expect(model.preview, same(preview));
    expect(model.error, '不支持 TPG 文件。');
    expect(model.result, isNull);
  });

  test('忙时忽略选择和确认，完成后才允许下一步', () async {
    final gate = Completer<LocalFile?>();
    final model = create(pick: ({required extensions, required maxBytes}) {
      picks++;
      return gate.future;
    });
    addTearDown(model.dispose);
    final pending = model.pick();
    expect(model.phase, SmartImportPhase.reading);
    expect(model.busy, true);
    await model.pick();
    expect(await model.confirm(), false);
    expect(picks, 1);
    gate.complete(selected);
    await pending;
    expect(model.phase, SmartImportPhase.ready);
    expect(model.busy, false);
  });

  test('角色保存、附带资源收编与重复卡跳过计数', () async {
    final model = create();
    addTearDown(model.dispose);
    await model.pick();
    expect(await model.confirm(), true);
    expect(model.phase, SmartImportPhase.done);
    expect(model.result?.addedCount, 1);
    expect(model.result?.character?.card.id, model.preview?.characterDraft?.card.id);
    expect(model.result?.worldbookLost, false);
    expect(catalog.catalog.worldbooks, hasLength(1));
    expect(await model.confirm(), false);
    expect(characters.saveAttempts, 1);
    await model.pick();
    expect(await model.confirm(), true);
    expect(model.result?.addedCount, 0);
    expect(model.result?.skippedCount, 1);
    expect(characters.saveAttempts, 2);
  });

  test('角色保存失败保留预览，不调用资源收编，重试成功', () async {
    var adoptions = 0;
    final model = create(adopt: (_) async {
      adoptions++;
      return (worldbookLost: false, regexLost: false);
    });
    addTearDown(model.dispose);
    await model.pick();
    final preview = model.preview;
    characters.failSave = true;
    expect(await model.confirm(), false);
    expect(model.preview, same(preview));
    expect(model.phase, SmartImportPhase.ready);
    expect(model.error, '无法保存角色卡，请检查设备存储后重试。');
    expect(adoptions, 0);
    expect(model.result, isNull);
    characters.failSave = false;
    expect(await model.confirm(), true);
    expect(adoptions, 1);
    expect(model.error, isNull);
  });

  test('附带资源失败通过独立标志返回，角色已完成且不再次保存', () async {
    final model = create(adopt: (_) async => (worldbookLost: true, regexLost: false));
    addTearDown(model.dispose);
    await model.pick();
    expect(await model.confirm(), true);
    expect(model.result?.worldbookLost, true);
    expect(model.result?.regexLost, false);
    expect(model.error, isNull);
    expect(await model.confirm(), false);
    expect(characters.saveAttempts, 1);
  });

  test('收编服务意外抛错仍返回角色保存结果和丢失标志', () async {
    final model = create(adopt: (_) async { throw const FormatException(); });
    addTearDown(model.dispose);
    await model.pick();
    expect(await model.confirm(), true);
    expect(model.result?.worldbookLost, true);
    expect(model.result?.regexLost, true);
    expect(model.error, isNull);
    expect(characters.saveAttempts, 1);
  });

  final resources = <(SmartImportKind, Object)>[
    (SmartImportKind.preset, {'prompts': []}),
    (SmartImportKind.worldbook, {'entries': {'0': {'key': ['词'], 'content': '正文'}}}),
    (SmartImportKind.regex, [{'findRegex': 'x', 'placement': [2]}, {'findRegex': 'y'}]),
    (SmartImportKind.quickPhrase, {
      'format': 'nyx.quick-phrases', 'version': 1,
      'phrases': [{'name': '问候', 'actionName': '问候', 'text': '你好'}],
    }),
  ];
  for (final (kind, document) in resources) {
    test('$kind 整批成功返回资源身份，保存失败不残留半批', () async {
      selected = (name: '资源.json', bytes: jsonBytes(document));
      final model = create();
      addTearDown(model.dispose);
      await model.pick();
      final preview = model.preview!;
      expect(preview.kind, kind);
      catalog.saveFailure = ResourceCatalogIssue.save;
      expect(await model.confirm(), false);
      expect(model.preview, same(preview));
      expect(model.error, '无法导入，预览已保留，请重试。');
      expect(catalog.catalog.revision, 0);
      for (final resourceKind in ResourceKind.values) {
        expect(catalog.catalog.resources(resourceKind), isEmpty);
      }
      catalog.saveFailure = null;
      expect(await model.confirm(), true);
      expect(model.result?.addedCount, preview.resources.length);
      expect(model.result?.skippedCount, 0);
      expect(model.result?.resources.map((item) => item.id),
          preview.resources.map((item) => item.id));
      expect(model.result?.resources.map((item) => item.kind),
          preview.resources.map((item) => item.kind));
      expect(catalog.catalog.revision, 1);
      expect(await model.confirm(), false);
      expect(catalog.saves, 2);
      expect(characters.saveAttempts, 0);
    });
  }

  test('预设确认后收编正则，保留兼容提示且不设为全局默认', () async {
    selected = (name: '预设.json', bytes: jsonBytes({
      'prompts': [],
      'extensions': {
        'regex_scripts': [
          {'findRegex': '/x/g', 'replaceString': '<div>合成</div>', 'placement': [2]},
        ],
      },
    }));
    final model = create();
    addTearDown(model.dispose);
    await model.pick();
    expect(model.preview?.requiresCompatibilityMode, isTrue);
    expect(catalog.catalog.regexRules, isEmpty);
    expect(await model.confirm(), isTrue);
    expect(catalog.catalog.presets, hasLength(1));
    expect(catalog.catalog.regexRules.single.scriptType, RegexScriptType.preset);
    expect(catalog.catalog.defaultPresetId, isNull);
  });

  test('资源包一次追加两类资源，目录冲突时整个批次失败', () async {
    selected = (name: '包.json', bytes: ResourceBundleMapper.encode(ResourceCatalogSnapshot(
      revision: 1,
      regexRules: [RegexRule(id: 'r', name: '规则', pattern: 'x', replacement: '', revision: 1)],
      quickPhrases: [const QuickPhrase(id: 'q', name: '问候', actionName: '问候', text: '你好', revision: 1)],
    )));
    final model = create();
    addTearDown(model.dispose);
    await model.pick();
    catalog.catalog = ResourceCatalogSnapshot(revision: 1);
    expect(await model.confirm(), false);
    expect(model.error, '目录已变化，请取消并重新导入。');
    expect(catalog.catalog.regexRules, isEmpty);
    expect(catalog.catalog.quickPhrases, isEmpty);
    await model.pick();
    expect(await model.confirm(), true);
    expect(model.result?.kind, SmartImportKind.resourceBundle);
    expect(model.result?.addedCount, 2);
    expect(catalog.catalog.revision, 2);
    expect(catalog.catalog.regexRules.single.id, isNot('r'));
    expect(catalog.catalog.regexRules.single.enabled, false);
    expect(catalog.catalog.quickPhrases.single.id, isNot('q'));
  });

  test('目录读取和预检失败保留旧预览', () async {
    final model = create();
    addTearDown(model.dispose);
    await model.pick();
    final preview = model.preview;
    selected = (name: '资源.json', bytes: jsonBytes({'prompts': []}));
    catalog.failLoad = true;
    await model.pick();
    expect(model.preview, same(preview));
    expect(model.error, '无法读取资源目录，请重试。');
    catalog.failLoad = false;
    catalog.catalog = ResourceCatalogSnapshot(revision: 1, presets: [
      for (var i = 0; i < 128; i++)
        (parseSmartImport(jsonBytes({'prompts': []}), fileName: '预设.json')
            .resources.single as Preset).withRevision(1),
    ]);
    await model.pick();
    expect(model.preview, same(preview));
    expect(model.error, '资源数量或内容超出限制，请减少选择。');
    expect(catalog.saves, 0);
  });

  for (final kind in [SmartImportKind.chatHistory, SmartImportKind.plugin,
      SmartImportKind.modelConfiguration]) {
    test('$kind 只给去向，不算失败也不保存', () async {
      final model = create(inspect: (_) async => SmartImportPreview(kind: kind, fileName: '文件'));
      addTearDown(model.dispose);
      await model.pick();
      expect(model.phase, SmartImportPhase.ready);
      expect(model.preview?.canImport, false);
      expect(model.error, isNull);
      expect(await model.confirm(), false);
      expect(characters.saveAttempts, 0);
      expect(catalog.loads, 0);
      expect(catalog.saves, 0);
    });
  }

  test('成功之后取消或失败保留完成状态，不能重复确认旧预览', () async {
    final model = create();
    addTearDown(model.dispose);
    await model.pick();
    await model.confirm();
    final result = model.result;
    selected = null;
    await model.pick();
    expect(model.phase, SmartImportPhase.done);
    expect(model.result, same(result));
    selected = (name: '未知', bytes: Uint8List(0));
    await model.pick();
    expect(model.phase, SmartImportPhase.done);
    expect(await model.confirm(), false);
    expect(characters.saveAttempts, 1);
    model.reset();
    expect(model.phase, SmartImportPhase.idle);
    expect(model.preview, isNull);
    expect(model.result, isNull);
    expect(model.error, isNull);
  });

  test('销毁后选择器迟到不继续识别也不通知', () async {
    final gate = Completer<LocalFile?>();
    var inspections = 0;
    var notifications = 0;
    final model = create(
      pick: ({required extensions, required maxBytes}) => gate.future,
      inspect: (file) async {
        inspections++;
        return parseSmartImport(file.bytes, fileName: file.name);
      },
    )..addListener(() => notifications++);
    final pending = model.pick();
    final before = notifications;
    model.dispose();
    gate.complete(selected);
    await pending;
    expect(inspections, 0);
    expect(notifications, before);
  });

  test('重置后旧识别结果不能覆盖新一次选择', () async {
    final gate = Completer<SmartImportPreview>();
    var inspections = 0;
    final entered = Completer<void>();
    final model = create(inspect: (file) {
      inspections++;
      if (inspections == 1) {
        entered.complete();
        return gate.future;
      }
      return Future.value(parseSmartImport(file.bytes, fileName: file.name));
    });
    addTearDown(model.dispose);
    final pending = model.pick();
    await entered.future;
    model.reset();
    selected = (name: '新角色.json', bytes: cardDocument(name: '新角色'));
    await model.pick();
    final current = model.preview;
    gate.complete(parseSmartImport(cardDocument(name: '旧角色'), fileName: '旧角色.json'));
    await pending;
    expect(model.preview, same(current));
    expect(model.preview?.characterDraft?.card.name, '新角色');
  });

  test('销毁后资源预检迟到不再通知或发布预览', () async {
    selected = (name: '预设.json', bytes: jsonBytes({'prompts': []}));
    final gate = Completer<SmartImportPreview>();
    final entered = Completer<void>();
    SmartImportPreview? ready;
    var notifications = 0;
    final model = create(prepare: (preview, current) {
      ready = prepareSmartImportResources(preview, current);
      entered.complete();
      return gate.future;
    })..addListener(() => notifications++);
    final pending = model.pick();
    await entered.future;
    final before = notifications;
    model.dispose();
    gate.complete(ready!);
    await pending;
    expect(notifications, before);
    expect(model.preview, isNull);
  });

  test('收编完成前销毁不发布角色结果或通知', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    var notifications = 0;
    final model = create(adopt: (_) async {
      entered.complete();
      await release.future;
      return (worldbookLost: false, regexLost: false);
    })..addListener(() => notifications++);
    await model.pick();
    final pending = model.confirm();
    await entered.future;
    final before = notifications;
    model.dispose();
    release.complete();
    expect(await pending, false);
    expect(characters.saveAttempts, 1);
    expect(model.result, isNull);
    expect(notifications, before);
  });

  test('保存期间 reset 立即清空界面，底层写入结束前不接受第二次保存', () async {
    final delayed = _DelayedCatalog();
    catalog = delayed;
    selected = (name: '预设.json', bytes: jsonBytes({'prompts': []}));
    final model = create();
    addTearDown(model.dispose);
    await model.pick();
    final pending = model.confirm();
    await delayed.entered.future;
    model.reset();
    expect(model.phase, SmartImportPhase.idle);
    expect(model.preview, isNull);
    expect(model.busy, true);
    await model.pick();
    expect(picks, 1);
    delayed.release.complete();
    expect(await pending, false);
    expect(model.busy, false);
    expect(model.result, isNull);
    expect(catalog.saves, 1);
  });

  test('保存期间重复调用不写第二次，销毁后写入返回不再通知', () async {
    final delayed = _DelayedCatalog();
    catalog = delayed;
    selected = (name: '预设.json', bytes: jsonBytes({'prompts': []}));
    var notifications = 0;
    final model = create()..addListener(() => notifications++);
    await model.pick();
    final pending = model.confirm();
    await delayed.entered.future;
    expect(model.phase, SmartImportPhase.saving);
    expect(await model.confirm(), false);
    await model.pick();
    expect(picks, 1);
    final before = notifications;
    model.dispose();
    delayed.release.complete();
    expect(await pending, false);
    expect(delayed.saves, 1);
    expect(model.result, isNull);
    expect(notifications, before);
  });
}

// 验证备份严格字段、时序与字面替换兼容、新身份和一次性追加修订。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

void main() {
  ResourceCatalogSnapshot source() => ResourceCatalogSnapshot(
    revision: 1,
    worldbooks: [
      Worldbook(
        id: 'book',
        name: '世界书',
        revision: 1,
        entries: [
          WorldbookEntry(id: 'entry', content: '正文', constant: true, sticky: 2),
        ],
      ),
    ],
    regexRules: [
      RegexRule(
        id: 'rule',
        name: '规则',
        revision: 1,
        pattern: '/x/g',
        replacement: r'$1',
        literalReplacement: true,
        runOnEdit: true,
      ),
    ],
  );
  test('备份保留v7世界书与v6字面量字段且恢复全部新身份停用正则', () {
    final original = source();
    final incoming = ResourceBundleMapper.decode(
      ResourceBundleMapper.encode(original),
    );
    expect(incoming.regexRules.single.literalReplacement, true);
    expect(incoming.worldbooks.single.entries.single.sticky, 2);
    final current = ResourceCatalogSnapshot();
    final drafts = freshBundleDrafts(incoming, current);
    expect(drafts.every((r) => r.revision == 0), true);
    expect(drafts.first.id, isNot('book'));
    final regex = drafts.whereType<RegexRule>().single;
    expect(regex.enabled, false);
    expect(regex.runOnEdit, true);
    expect(regex.literalReplacement, true);
    expect(
      drafts.whereType<Worldbook>().single.entries.single.id,
      isNot('entry'),
    );
    final next = prepareCatalogAppend(current, drafts, expectedRevision: 0);
    expect(next.revision, 1);
    expect(next.defaultPresetId, isNull);
    expect(current.worldbooks, isEmpty);
  });
  test('重复JSON键和未知授权字段拒绝', () {
    final root = jsonDecode(
      utf8.decode(ResourceBundleMapper.encode(source())),
    ) as Map<String, dynamic>;
    root['pluginGrants'] = [];
    expect(
      () => ResourceBundleMapper.decode(utf8.encode(jsonEncode(root))),
      throwsA(isA<ResourceCatalogException>()),
    );
    expect(
      () => ResourceBundleMapper.decode(
        utf8.encode('{"format":"a","format":"b"}'),
      ),
      throwsA(isA<ResourceCatalogException>()),
    );
  });
  test('追加冲突不会修改当前快照', () {
    final current = source();
    expect(
      () => prepareCatalogAppend(current, [], expectedRevision: 0),
      throwsA(isA<ResourceCatalogException>()),
    );
    expect(current.revision, 1);
  });
}

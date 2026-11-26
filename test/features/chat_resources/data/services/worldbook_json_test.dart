// 验证世界书复用共享解析器的重复键、深度、节点和字节边界及脱敏错误分类。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_resource_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_json.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

import 'worldbook_migration_fixture.dart';

Matcher _issue(ResourceCatalogIssue issue) => throwsA(
  isA<ResourceCatalogException>().having((error) => error.issue, 'issue', issue),
);

Map<String, Object?> _nested(int depth) {
  Object? child = null;
  for (var level = 1; level < depth; level++) {
    child = [child];
  }
  return {'entries': <String, Object?>{}, 'future': child};
}

void main() {
  test('世界书允许有界深层扩展但目录深度仍为 8', () {
    final boundary = jsonEncode(_nested(worldbookSourceMaxDepth));
    expect(readWorldbookDocument(boundary), _nested(worldbookSourceMaxDepth));
    final imported = importStWorldbook(utf8.encode(boundary), name: '深层合成', id: 'deep');
    final catalog = ResourceCatalogSnapshot(revision: 1, worldbooks: [imported.withRevision(1)]);
    final loaded = ResourceCatalogMapper.decode(ResourceCatalogMapper.encode(catalog));
    expect(jsonDecode(utf8.decode(exportStResource(loaded.worldbooks.single))),
        _nested(worldbookSourceMaxDepth));
    expect(() => readWorldbookDocument(jsonEncode(_nested(worldbookSourceMaxDepth + 1))),
        _issue(ResourceCatalogIssue.tooLarge));
    expect(() => ResourceCatalogMapper.decodeJson(utf8.encode(boundary)),
        _issue(ResourceCatalogIssue.tooLarge));
    expect(ResourceCatalogMapper.decodeJson(utf8.encode(jsonEncode(_nested(8)))), _nested(8));
  });

  test('节点总数跨集合累计，字节上限按 UTF8 计算', () {
    final limit = ResourceCatalogLimits.worldbookSourceNodes;
    final exact = {'entries': {}, 'future': List.filled(limit - 3, null)};
    expect(readWorldbookDocument(jsonEncode(exact)), exact);
    expect(() => readWorldbookDocument(jsonEncode({
      'entries': {}, 'left': List.filled(limit ~/ 2, null),
      'right': List.filled(limit ~/ 2, null),
    })), _issue(ResourceCatalogIssue.tooLarge));
    final multibyte = jsonEncode({
      'entries': {}, 'future': ''.padRight(worldbookSourceMaxBytes ~/ 3 + 1, '界'),
    });
    expect(multibyte.length, lessThan(worldbookSourceMaxBytes));
    expect(() => readWorldbookDocument(multibyte), _issue(ResourceCatalogIssue.tooLarge));
  });

  test('重复转义键、非法结构和 UTF8 损坏归为 corrupt 且不带原文', () {
    for (final bytes in [
      utf8.encode(r'{"entries":{},"future":{"a":"secret","\u0061":"other"}}'),
      utf8.encode('{"entries":{},"future":["secret",}'),
      <int>[0xff, 0xfe],
    ]) {
      expect(() => readWorldbookJson(bytes), _issue(ResourceCatalogIssue.corrupt));
      expect(() => importStWorldbook(bytes, name: '合成'), throwsA(
        isA<ResourceImportException>().having((error) => error.issue, 'issue', ResourceImportIssue.unreadable),
      ));
      try {
        readWorldbookJson(bytes);
        fail('必须拒绝非法输入');
      } on ResourceCatalogException catch (error) {
        expect(error.toString(), isNot(contains('secret')));
      }
    }
  });

  test('未知字段里的非有限数值归为 invalid，导入归为 unrecognized', () {
    for (final number in ['1e9999', '-1e9999']) {
      final bytes = utf8.encode('{"entries":{},"future":$number}');
      expect(() => readWorldbookJson(bytes), _issue(ResourceCatalogIssue.invalid));
      expect(() => importStWorldbook(bytes, name: '合成'), throwsA(
        isA<ResourceImportException>().having((error) => error.issue, 'issue', ResourceImportIssue.unrecognized),
      ));
    }
  });

  test('目录内嵌世界书和词条原文也拒绝损坏及超限且不泄露原文', () {
    final valid = ResourceCatalogMapper.encode(ResourceCatalogSnapshot(
      revision: 1,
      worldbooks: [syntheticMigrationWorldbook().withRevision(1)],
    ));
    final malformed = <(String, ResourceCatalogIssue)>[
      (r'{"entries":{},"secret":1,"\u0073ecret":2}', ResourceCatalogIssue.corrupt),
      ('{"entries":{},"secret":1e9999}', ResourceCatalogIssue.corrupt),
      ('{"secret":', ResourceCatalogIssue.corrupt),
      (jsonEncode(_nested(worldbookSourceMaxDepth + 1)), ResourceCatalogIssue.tooLarge),
    ];
    for (final entrySource in [false, true]) {
      for (final (source, issue) in malformed) {
        final document = jsonDecode(utf8.decode(valid)) as Map;
        final book = (document['worldbooks'] as List).single as Map;
        final archive = entrySource
            ? ((book['entries'] as List).first as Map)['compatibility'] as Map
            : book['source'] as Map;
        archive['document'] = source;
        final bytes = utf8.encode(jsonEncode(document));
        expect(() => ResourceCatalogMapper.decode(bytes), _issue(issue));
        try {
          ResourceCatalogMapper.decode(bytes);
          fail('必须拒绝损坏归档');
        } on ResourceCatalogException catch (error) {
          expect(error.toString(), isNot(contains('secret')));
        }
      }
    }
  });

  test('导出保留世界书超限分类并对非法原文脱敏', () {
    Worldbook book(String document) => Worldbook(
      id: 'b', name: '合成', entries: const [],
      source: WorldbookSource(document: document, projectedName: '合成'),
    );
    expect(() => exportStResource(book(jsonEncode(_nested(worldbookSourceMaxDepth + 1)))),
        throwsA(isA<StResourceExportTooLarge>()));
    expect(() => exportStResource(book('{"secret":')), throwsA(
      isA<ArgumentError>().having((error) => error.toString(), 'redaction',
          allOf(contains('<redacted>'), isNot(contains('secret')))),
    ));
  });
}

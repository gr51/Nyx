// 验证首启默认资源仅在空目录注入并满足完整编解码与校验约束。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/nyx_default_resources.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';

import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  test('空目录注入默认预设世界书与正则，非空目录不重复覆盖', () async {
    final repo = MemoryResourceCatalogRepository();

    final seeded = await NyxDefaultResources.seedIfEmpty(
      repo.load,
      repo.append,
      repo.setDefaultPreset,
    );
    expect(seeded, isNotNull);
    expect(seeded!.defaultPresetId, NyxDefaultResources.defaultPresetId);
    expect(seeded.presets, hasLength(1));
    expect(seeded.worldbooks, hasLength(1));
    expect(seeded.regexRules, hasLength(2));

    final encoded = ResourceCatalogMapper.encode(seeded);
    final decoded = ResourceCatalogMapper.decode(encoded);
    expect(decoded.defaultPresetId, NyxDefaultResources.defaultPresetId);
    expect(decoded.presets.single.prompts, hasLength(10));

    final secondAttempt = await NyxDefaultResources.seedIfEmpty(
      repo.load,
      repo.append,
      repo.setDefaultPreset,
    );
    expect(secondAttempt, isNull);
  });
}

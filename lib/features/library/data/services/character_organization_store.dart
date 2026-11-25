// 串行合并并原子保存角色整理侧车文件，不改写导入原文或头像。
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../../domain/models/character_organization.dart';
import 'character_organization_mapper.dart';

final class CharacterOrganizationStore {
  const CharacterOrganizationStore(this.file);

  final AtomicDocumentFile file;

  Future<Map<String, CharacterOrganization>> load() async {
    final bytes = await file.read();
    return bytes == null ? const {} : CharacterOrganizationMapper.decode(bytes);
  }

  Future<CharacterOrganization> update(
    String id, {
    bool? isFavorite,
    List<String>? tags,
  }) async {
    if (!CharacterOrganization.validId(id)) {
      throw const FormatException('Invalid character identity');
    }
    final normalized = tags == null
        ? null
        : CharacterOrganization.normalizeTags(tags);
    return file.exclusive(() async {
      final before = await file.read();
      final entries = before == null
          ? <String, CharacterOrganization>{}
          : Map<String, CharacterOrganization>.of(
              CharacterOrganizationMapper.decode(before),
            );
      final next = (entries[id] ?? CharacterOrganization()).copyWith(
        isFavorite: isFavorite,
        tags: normalized,
      );
      if (next.isEmpty) {
        entries.remove(id);
      } else {
        entries[id] = next;
      }
      await file.replace(
        expected: before,
        next: CharacterOrganizationMapper.encode(entries),
      );
      return next;
    });
  }
}

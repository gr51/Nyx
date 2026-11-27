// 提供新词条草稿与检查世界书结构的规则，供编辑、导入和存储共用。
import 'dart:convert';

import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';
import '../models/worldbook_character_filter.dart';
import '../models/worldbook_entry.dart';

enum WorldbookProblem { invalid, tooLarge }

final _controls = RegExp(r'[\x00-\x1f\x7f]');

/// Finds what keeps [book] from being stored or sent, or null when it is
/// sound. The name and identity of the book itself are checked elsewhere.
WorldbookProblem? checkWorldbook(Worldbook book) {
  if (book.entries.length > ResourceCatalogLimits.entries) {
    return WorldbookProblem.tooLarge;
  }
  final ids = <String>{};
  var length = 0;
  var sourceLength = book.source == null
      ? 0 : utf8.encode(book.source!.document).length;
  if (sourceLength > ResourceCatalogLimits.worldbookSource) {
    return WorldbookProblem.tooLarge;
  }
  for (final entry in book.entries) {
    final compatibility = entry.compatibility;
    final documentLength = compatibility.document == null
        ? 0 : utf8.encode(compatibility.document!).length;
    sourceLength += documentLength;
    if (documentLength > ResourceCatalogLimits.worldbookSource ||
        sourceLength > ResourceCatalogLimits.worldbookSources ||
        compatibility.triggers.length > 64 ||
        compatibility.automationId.length > ResourceCatalogLimits.keyLength ||
        compatibility.outletName.length > ResourceCatalogLimits.keyLength) {
      return WorldbookProblem.tooLarge;
    }
    final filter = compatibility.characterFilterRule;
    if (filter != null &&
        (compatibility.characterFilter || !filter.hasSelectors ||
            !WorldbookCharacterFilter.validSelectors(filter.names) ||
            !WorldbookCharacterFilter.validSelectors(filter.tags))) {
      return WorldbookProblem.invalid;
    }
    final level = compatibility.recursionDelayLevel;
    if ((level != null &&
            (!level.isFinite || level < 1 || level > WorldbookEntry.maxTiming)) ||
        (compatibility.sourceKey?.length ?? 0) > ResourceCatalogLimits.keyLength ||
        compatibility.automationId.contains(_controls) ||
        compatibility.outletName.contains(_controls) ||
        compatibility.triggers.any((trigger) =>
            trigger.length > ResourceCatalogLimits.keyLength || trigger.contains(_controls))) {
      return WorldbookProblem.invalid;
    }
    if (entry.content.length > ResourceCatalogLimits.entryContent ||
        entry.keys.length > ResourceCatalogLimits.keys ||
        entry.secondaryKeys.length > ResourceCatalogLimits.keys) {
      return WorldbookProblem.tooLarge;
    }
    length += entry.content.length;
    final scanDepth = entry.scanDepth;
    if (!ResourceCatalogLimits.validId(entry.id) ||
        !ids.add(entry.id) ||
        entry.name.length > ResourceCatalogLimits.name ||
        entry.name.contains(_controls) ||
        entry.content.contains('\u0000') ||
        !_validKeys(entry.keys) ||
        !_validKeys(entry.secondaryKeys) ||
        entry.group.length > ResourceCatalogLimits.keyLength ||
        entry.group.contains(_controls) ||
        !_within(entry.order, 0, WorldbookEntry.maxOrder) ||
        !_within(entry.depth, 0, WorldbookEntry.maxDepth) ||
        !_within(entry.recursionDelayLevel.toInt(), 0, WorldbookEntry.maxTiming) ||
        !_within(entry.probability, 0, 100) ||
        !_within(entry.groupWeight, 1, WorldbookEntry.maxGroupWeight) ||
        [entry.sticky, entry.cooldown, entry.delay].any(
          (value) => value != null && !_within(value, 0, WorldbookEntry.maxTiming),
        ) ||
        (scanDepth != null &&
            !_within(scanDepth, 0, WorldbookEntry.maxScanDepth))) {
      return WorldbookProblem.invalid;
    }
  }
  return length > ResourceCatalogLimits.worldbookContent
      ? WorldbookProblem.tooLarge
      : null;
}

/// Splits what was typed one key per line into keys, dropping blank lines
/// and repeats.
List<String> worldbookKeysFromText(String text) => {
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
}.toList();

/// What is wrong with [keys] as typed, or null. Texts are shown to the user.
String? worldbookKeysProblem(List<String> keys) {
  if (keys.length > ResourceCatalogLimits.keys) {
    return '最多 ${ResourceCatalogLimits.keys} 个关键词';
  }
  return _validKeys(keys)
      ? null
      : '每个关键词最多 ${ResourceCatalogLimits.keyLength} 个字符，不能包含控制字符';
}

/// Identifiers are exact; ignore blank lines without trimming a valid line.
List<String> worldbookFilterSelectorsFromText(String text) => text
    .replaceAll('\r\n', '\n')
    .split('\n')
    .where((line) => line.trim().isNotEmpty)
    .toList();

String? worldbookFilterSelectorsProblem(List<String> values) {
  if (values.length > ResourceCatalogLimits.keys) {
    return '最多 ${ResourceCatalogLimits.keys} 项';
  }
  return WorldbookCharacterFilter.validSelectors(values) ? null
      : '每项最多 ${ResourceCatalogLimits.keyLength} 个字符，不能包含控制字符';
}

bool _validKeys(List<String> keys) =>
    keys.toSet().length == keys.length &&
    keys.every(
      (key) => ResourceCatalogLimits.validLabel(
        key,
        ResourceCatalogLimits.keyLength,
      ),
    );

bool _within(int value, int min, int max) => value >= min && value <= max;

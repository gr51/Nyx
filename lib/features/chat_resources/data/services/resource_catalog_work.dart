// 按输入规模调度目录纯计算，隔离大文档编解码并保留原有校验与修订语义。
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/preset_order_projection.dart';
import 'resource_catalog_append.dart';
import 'resource_catalog_mapper.dart';

const resourceCatalogInlineBytes = 64 * 1024;

/// Only pass pure computations created outside repository/file-store scopes:
/// closures can otherwise capture queues, plugins or an injected test store.
Future<T> runResourceCatalogWork<T>(int inputSize, T Function() work) =>
    inputSize < resourceCatalogInlineBytes
    ? Future.sync(work)
    : Isolate.run(work, debugName: 'resource-catalog');

Future<ResourceCatalogSnapshot> loadResourceCatalog(
  Uint8List? bytes, {
  bool projectStPreset = false,
  String? characterId,
  String? presetId,
  bool useDefaultPreset = true,
  PromptGenerationMode? generationMode,
}) => runResourceCatalogWork(bytes?.length ?? 0, () {
  final snapshot = bytes == null
      ? ResourceCatalogSnapshot()
      : ResourceCatalogMapper.decode(bytes);
  if (!projectStPreset) return snapshot;
  return projectResourceCatalogSnapshot(
    snapshot,
    characterId: characterId,
    presetId: presetId,
    useDefaultPreset: useDefaultPreset,
    generationMode: generationMode,
  );
});

Future<ResourceCatalogSnapshot> projectResourceCatalog(
  ResourceCatalogSnapshot snapshot, {
  String? characterId,
  String? presetId,
  bool useDefaultPreset = true,
  PromptGenerationMode? generationMode,
}) async {
  snapshot = snapshot.copyWith(projectedCharacterId: () => characterId);
  final targetPresetId = useDefaultPreset ? snapshot.defaultPresetId : presetId;
  if (targetPresetId == null) return snapshot;
  final targetIndex = snapshot.presets.indexWhere(
    (p) => p.id == targetPresetId,
  );
  if (targetIndex < 0) return snapshot;
  final target = snapshot.presets[targetIndex];
  final workSize =
      target.prompts.fold<int>(
        0,
        (size, prompt) => size + 128 + prompt.content.length,
      ) +
      target.promptOrders.fold<int>(
        0,
        (size, order) => size + 128 + order.entries.length * 128,
      );
  final projected = await runResourceCatalogWork(
    workSize,
    () => projectPresetForOwner(
      target,
      ownerId: characterId,
      generationMode: generationMode,
    ),
  );
  if (identical(projected, target)) return snapshot;
  return snapshot.copyWith(
    presets: [
      for (var i = 0; i < snapshot.presets.length; i++)
        i == targetIndex ? projected : snapshot.presets[i],
    ],
  );
}

ResourceCatalogSnapshot projectResourceCatalogSnapshot(
  ResourceCatalogSnapshot snapshot, {
  String? characterId,
  String? presetId,
  bool useDefaultPreset = true,
  PromptGenerationMode? generationMode,
}) {
  snapshot = snapshot.copyWith(projectedCharacterId: () => characterId);
  final targetPresetId = useDefaultPreset ? snapshot.defaultPresetId : presetId;
  if (targetPresetId == null) return snapshot;
  return snapshot.copyWith(
    presets: [
      for (final preset in snapshot.presets)
        if (targetPresetId == preset.id)
          projectPresetForOwner(
            preset,
            ownerId: characterId,
            generationMode: generationMode,
          )
        else
          preset,
    ],
  );
}

enum ResourceCatalogEditKind {
  create,
  update,
  delete,
  append,
  setDefault,
  setDefaultWorldbooks,
  setCharacterWorldbooks,
  clearCharacterWorldbooks,
}

/// Sendable edit inputs, rather than repository closures. In particular the
/// trash callback and its repository never cross the isolate boundary.
final class ResourceCatalogEdit {
  ResourceCatalogEdit(
    this.kind, {
    this.resource,
    List<CatalogResource> drafts = const [],
    this.expectedRevision,
    this.presetId,
    this.characterId,
    this.primaryWorldbookId,
    List<String> worldbookIds = const [],
  }) : drafts = List.unmodifiable(drafts),
       worldbookIds = List.unmodifiable(worldbookIds);

  final ResourceCatalogEditKind kind;
  final CatalogResource? resource;
  final List<CatalogResource> drafts;
  final int? expectedRevision;
  final String? presetId;
  final String? characterId;
  final String? primaryWorldbookId;
  final List<String> worldbookIds;

  // A cheap, conservative work estimate for edits to an empty/small file.
  // Stop at the threshold; never encode/validate a draft just to size it.
  int get inputSize {
    var size = 0;
    for (final value in [?resource, ...drafts]) {
      size += 1024 + value.id.length + value.name.length;
      switch (value) {
        case Preset():
          size +=
              (value.sourceArchive?.document.length ?? 0) +
              value.newChatPrompt.length +
              value.newExampleChatPrompt.length;
          for (final prompt in value.prompts) {
            size += 1024 + prompt.content.length;
            if (size >= resourceCatalogInlineBytes) return size;
          }
        case Worldbook():
          size += value.source?.document.length ?? 0;
          for (final entry in value.entries) {
            size +=
                2048 +
                entry.content.length +
                (entry.compatibility.document?.length ?? 0);
            for (final key in entry.keys.followedBy(entry.secondaryKeys)) {
              size += key.length;
              if (size >= resourceCatalogInlineBytes) return size;
            }
            if (size >= resourceCatalogInlineBytes) return size;
          }
        case RegexRule():
          size +=
              value.pattern.length +
              value.replacement.length +
              (value.scriptSource?.document.length ?? 0);
          for (final trim in value.trimStrings) {
            size += trim.length;
            if (size >= resourceCatalogInlineBytes) return size;
          }
        case QuickPhrase():
          size += value.actionName.length + value.text.length;
      }
      if (size >= resourceCatalogInlineBytes) return size;
    }
    return size;
  }

  ResourceCatalogSnapshot apply(ResourceCatalogSnapshot current) {
    if (kind == ResourceCatalogEditKind.append) {
      return prepareCatalogAppend(
        current,
        drafts,
        expectedRevision: expectedRevision!,
      );
    }
    if (expectedRevision != null && current.revision != expectedRevision) {
      _conflict();
    }
    final values = _all(current);
    var defaultId = current.defaultPresetId;
    var defaultWorldbookIds = current.defaultWorldbookIds;
    var characterBindings = current.characterWorldbookBindings;
    switch (kind) {
      case ResourceCatalogEditKind.create:
        final value = resource!;
        ResourceCatalogMapper.validateResource(value);
        if (value.revision != 0) {
          throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
        }
        if (values.any((r) => r.id == value.id)) _conflict();
        values.add(value.withRevision(current.revision + 1));
      case ResourceCatalogEditKind.update:
        final value = resource!;
        ResourceCatalogMapper.validateResource(value);
        if (expectedRevision != null && current.revision != expectedRevision) {
          _conflict();
        }
        values[_index(values, value)] = value.withRevision(
          current.revision + 1,
        );
      case ResourceCatalogEditKind.delete:
        final value = resource!;
        values.removeAt(_index(values, value));
        if (defaultId == value.id) defaultId = null;
        if (value.kind == ResourceKind.worldbook) {
          defaultWorldbookIds = [
            for (final id in defaultWorldbookIds)
              if (id != value.id) id,
          ];
          characterBindings = {
            for (final entry in characterBindings.entries)
              entry.key: CharacterWorldbookBinding(
                primaryId: entry.value.primaryId == value.id
                    ? null
                    : entry.value.primaryId,
                additionalIds: [
                  for (final id in entry.value.additionalIds)
                    if (id != value.id) id,
                ],
              ),
          };
        }
      case ResourceCatalogEditKind.setDefault:
        if (current.revision != expectedRevision) _conflict();
        if (presetId != null && !current.presets.any((p) => p.id == presetId)) {
          throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
        }
        defaultId = presetId;
      case ResourceCatalogEditKind.setDefaultWorldbooks:
        if (current.revision != expectedRevision) _conflict();
        defaultWorldbookIds = worldbookIds;
      case ResourceCatalogEditKind.setCharacterWorldbooks:
        if (current.revision != expectedRevision) _conflict();
        final owner = characterId;
        if (owner == null || !ResourceCatalogLimits.validId(owner)) {
          throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
        }
        characterBindings = {
          ...characterBindings,
          owner: CharacterWorldbookBinding(
            primaryId: primaryWorldbookId,
            additionalIds: worldbookIds,
          ),
        };
      case ResourceCatalogEditKind.clearCharacterWorldbooks:
        if (current.revision != expectedRevision) _conflict();
        final owner = characterId;
        if (owner == null || !ResourceCatalogLimits.validId(owner)) {
          throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
        }
        characterBindings = {
          for (final entry in characterBindings.entries)
            if (entry.key != owner) entry.key: entry.value,
        };
      case ResourceCatalogEditKind.append:
        throw StateError('Append handled above');
    }
    return current.copyWith(
      revision: current.revision + 1,
      defaultPresetId: () => defaultId,
      defaultWorldbookIds: defaultWorldbookIds,
      characterWorldbookBindings: characterBindings,
      presets: values.whereType<Preset>().toList(),
      worldbooks: values.whereType<Worldbook>().toList(),
      regexRules: values.whereType<RegexRule>().toList(),
      quickPhrases: values.whereType<QuickPhrase>().toList(),
    );
  }
}

typedef ResourceCatalogEditResult = ({
  ResourceCatalogSnapshot current,
  ResourceCatalogSnapshot next,
  Uint8List bytes,
});

Future<ResourceCatalogEditResult> editResourceCatalog(
  Uint8List? before,
  ResourceCatalogEdit edit, {
  ResourceCatalogSnapshot? cachedCurrent,
}) => runResourceCatalogWork((before?.length ?? 0) + edit.inputSize, () {
  final current =
      cachedCurrent ??
      (before == null
          ? ResourceCatalogSnapshot()
          : ResourceCatalogMapper.decode(before));
  if (current.revision >= ResourceCatalogLimits.revision) {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  }
  final next = edit.apply(current);
  return (
    current: current,
    next: next,
    bytes: ResourceCatalogMapper.encode(next),
  );
});

/// Always validate the fresh reread before testing equality: corrupt or future
/// versions retain their failure type even if their bytes also differ.
Future<void> checkResourceCatalogPublication(
  Uint8List? current,
  Uint8List? expected,
) => runResourceCatalogWork(
  (current?.length ?? 0) + (expected?.length ?? 0),
  () {
    if (resourceCatalogBytesEqual(current, expected)) return;
    if (current != null) ResourceCatalogMapper.decode(current);
    _conflict();
  },
);

bool resourceCatalogBytesEqual(Uint8List? a, Uint8List? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  if (a.length != b.length) return false;
  final fullWords = a.length >> 3;
  if (fullWords > 0 && a.offsetInBytes % 8 == 0 && b.offsetInBytes % 8 == 0) {
    final a64 = Uint64List.view(a.buffer, a.offsetInBytes, fullWords);
    final b64 = Uint64List.view(b.buffer, b.offsetInBytes, fullWords);
    for (var i = 0; i < fullWords; i++) {
      if (a64[i] != b64[i]) return false;
    }
    for (var i = fullWords << 3; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

int _index(List<CatalogResource> values, CatalogResource resource) {
  final index = values.indexWhere(
    (r) => r.id == resource.id && r.kind == resource.kind,
  );
  if (index < 0 || values[index].revision != resource.revision) _conflict();
  return index;
}

List<CatalogResource> _all(ResourceCatalogSnapshot s) => [
  ...s.presets,
  ...s.worldbooks,
  ...s.regexRules,
  ...s.quickPhrases,
];

Never _conflict() =>
    throw const ResourceCatalogException(ResourceCatalogIssue.conflict);

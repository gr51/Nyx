// 在格式边界一次编译全部所有者顺序，供原生运行时直接消费。
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/preset_prompt_order.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import 'st_preset_fields.dart';
import 'st_preset_projection.dart';

typedef StPresetNormalized = ({
  Preset preset,
  Map<String, String?> identifiers,
});

StPresetNormalized compileStPresetOrders(
  Map<String, dynamic> document, {
  required String name,
  required String id,
  String Function() newId = newOpaqueId,
  Map<String, String?> promptIdentifiers = const {},
  String? selectedOwnerId,
}) {
  final reserved = promptIdentifiers.keys.toSet();
  final bindings = <String, String>{};
  for (final entry in promptIdentifiers.entries) {
    // The only synthetic definition is mandatory history. Its null binding
    // retains archival absence while keeping its identity across compilation.
    bindings[entry.value ?? 'chatHistory'] = entry.key;
  }
  final definitions = <String, PresetPrompt>{};
  final identifiers = <String, String?>{};
  final used = <String>{};
  final orders = <PresetPromptOrder>[];
  final rawOrders = (document['prompt_order'] as List?) ?? const [];
  final owners = [
    for (final value in rawOrders) '${(value as Map)['character_id']}',
  ];
  final shared = ['100001', '100000'].where(owners.contains).firstOrNull;
  Preset? settings;

  String identity(String identifier, String proposed) {
    final bound = bindings[identifier];
    if (bound != null && used.add(bound)) return bound;
    if (!reserved.contains(proposed) && used.add(proposed)) return proposed;
    for (var attempt = 0; attempt < 32; attempt++) {
      final value = newId();
      if (ResourceCatalogLimits.validId(value) &&
          !reserved.contains(value) &&
          used.add(value)) {
        return value;
      }
    }
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }

  void compile(String? owner, String groupId) {
    final view = projectStPreset(
      document,
      name: name,
      presetId: () => id,
      newId: newId,
      characterId: owner,
    );
    settings ??= view.preset;
    final entries = <PresetPromptOrderEntry>[];
    for (final prompt in view.preset.prompts) {
      final identifier =
          view.identifiers[prompt.id] ??
          stPresetIdentifiers[prompt.slot] ??
          prompt.id;
      final canonical = definitions.putIfAbsent(identifier, () {
        final mapped = prompt.copyWith(id: identity(identifier, prompt.id));
        identifiers[mapped.id] = view.identifiers[prompt.id];
        return mapped;
      });
      entries.add(
        PresetPromptOrderEntry(promptId: canonical.id, enabled: prompt.enabled),
      );
    }
    orders.add(
      PresetPromptOrder(id: groupId, ownerId: owner, entries: entries),
    );
  }

  // Compile the default first so shared definition defaults retain its view.
  compile(
    shared,
    shared == null ? 'order-default' : 'order-${owners.indexOf(shared)}',
  );
  for (var i = 0; i < owners.length; i++) {
    if (owners[i] != shared) compile(owners[i], 'order-$i');
  }
  final defaultId = orders.first.id;
  final selected =
      orders
          .where((order) => order.ownerId == selectedOwnerId)
          .firstOrNull
          ?.id ??
      defaultId;
  return (
    preset: settings!.copyWith(
      prompts: definitions.values.toList(),
      promptOrders: orders,
      defaultPromptOrderId: () => defaultId,
      selectedPromptOrderId: () => selected,
    ),
    identifiers: identifiers,
  );
}

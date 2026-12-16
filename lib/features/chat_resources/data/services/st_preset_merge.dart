// 对照导入基线回写共享提示词和所有者顺序，并在格式边界表达默认组。
import 'dart:convert';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/preset_prompt_order.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_export_repository.dart';
import 'st_preset_document.dart';
import 'st_preset_fields.dart';
import 'st_preset_normalizer.dart';
import 'st_preset_projection.dart';

StPresetMerge mergeStPreset(Preset preset) {
  final source = preset.stSource;
  if (source == null) {
    _unsupported();
  }
  if (source.promptIdentifiers != null) return _mergeNativeOrders(preset);
  final baseline = StPresetDocument.baseline(source);
  return _Merge(preset, baseline).apply();
}

StPresetMerge _mergeNativeOrders(Preset preset) {
  final source = preset.stSource!;
  final root = StPresetDocument.readDocument(source);
  final compiled = compileStPresetOrders(
    root,
    name: preset.name,
    id: preset.id,
    promptIdentifiers: source.promptIdentifiers!,
  );
  final baseline = compiled.preset;
  if (preset.promptOrders.any((group) => group.ownerId == null) &&
      preset.promptOrders.any((group) => group.ownerId == '100001')) {
    _unsupported();
  }
  final old = {for (final prompt in baseline.prompts) prompt.id: prompt};
  final current = {for (final prompt in preset.prompts) prompt.id: prompt};
  final definitions = root['prompts'] as List;
  final identifiers = <String, String>{};
  final occupied = <String>{
    for (final value in definitions.whereType<Map<String, dynamic>>())
      if (value['identifier'] is String) value['identifier'] as String,
    for (final owner in (root['prompt_order'] as List?) ?? const [])
      for (final item in (owner as Map)['order'] as List)
        (item as Map)['identifier'] as String,
  };
  for (final prompt in preset.prompts) {
    final previous = old[prompt.id];
    if (previous != null && previous.slot != prompt.slot) _unsupported();
    final identifier =
        source.promptIdentifiers![prompt.id] ??
        stPresetIdentifiers[prompt.slot] ??
        prompt.id;
    if ((prompt.slot == null && stPresetSlots.containsKey(identifier)) ||
        (previous == null && !occupied.add(identifier))) {
      _unsupported();
    }
    identifiers[prompt.id] = identifier;
    if (previous == null) {
      definitions.add(stPromptDocument(prompt, identifier));
    } else if (_fieldsChanged(prompt, previous)) {
      final matches = definitions
          .whereType<Map<String, dynamic>>()
          .where((value) => value['identifier'] == identifier)
          .toList();
      if (matches.length > 1) _unsupported();
      final definition =
          matches.firstOrNull ?? stPromptDocument(prompt, identifier);
      if (matches.isEmpty) definitions.add(definition);
      _patchPrompt(definition, prompt, previous);
    }
  }
  final removed = <String>{
    for (final prompt in baseline.prompts)
      if (!current.containsKey(prompt.id)) ?compiled.identifiers[prompt.id],
  };
  definitions.removeWhere(
    (value) => value is Map && removed.contains(value['identifier']),
  );
  final orders = (root['prompt_order'] as List?) ?? <dynamic>[];
  final owners = preset.promptOrders.map((group) => group.ownerId).toSet();
  final oldOwners = baseline.promptOrders.map((group) => group.ownerId).toSet();
  orders.removeWhere(
    (value) =>
        oldOwners.contains('${(value as Map)['character_id']}') &&
        !owners.contains('${value['character_id']}'),
  );
  for (final value in orders.cast<Map<String, dynamic>>()) {
    (value['order'] as List).removeWhere(
      (entry) => removed.contains((entry as Map)['identifier']),
    );
  }
  final known = compiled.identifiers.values.whereType<String>().toSet();
  for (final group in preset.promptOrders) {
    final before = baseline.promptOrders
        .where((value) => value.ownerId == group.ownerId)
        .firstOrNull;
    if (before != null && _sameEntries(before.entries, group.entries)) continue;
    final owner = group.ownerId ?? '100001';
    var target = orders
        .cast<Map<String, dynamic>>()
        .where((value) => '${value['character_id']}' == owner)
        .firstOrNull;
    if (target == null) {
      target = {'character_id': owner, 'order': <dynamic>[]};
      orders.add(target);
    }
    final entries = (target['order'] as List).cast<Map<String, dynamic>>();
    final byIdentifier = <String, Map<String, dynamic>>{};
    for (final entry in entries) {
      if (byIdentifier.containsKey(entry['identifier'])) _unsupported();
      byIdentifier[entry['identifier'] as String] = entry;
    }
    final previousEntries = {
      for (final entry in before?.entries ?? <PresetPromptOrderEntry>[])
        entry.promptId: entry,
    };
    final replacement = <Map<String, dynamic>>[];
    for (final entry in group.entries) {
      final identifier = identifiers[entry.promptId];
      if (identifier == null) _unsupported();
      final value =
          byIdentifier[identifier] ??
          {'identifier': identifier, 'enabled': entry.enabled};
      if (previousEntries[entry.promptId]?.enabled != entry.enabled) {
        value['enabled'] = entry.enabled;
      }
      replacement.add(value);
    }
    final pending = replacement.iterator;
    final mergedEntries = <dynamic>[];
    for (final entry in entries) {
      if (known.contains(entry['identifier'])) {
        if (pending.moveNext()) mergedEntries.add(pending.current);
      } else {
        mergedEntries.add(entry);
      }
    }
    while (pending.moveNext()) {
      mergedEntries.add(pending.current);
    }
    target['order'] = mergedEntries;
  }
  if (root.containsKey('prompt_order') || orders.isNotEmpty) {
    root['prompt_order'] = orders;
  }
  _patchPresetSettings(root, preset, baseline);
  return StPresetMerge(
    root,
    ensureStPresetDefaultOrder(root, preset, identifiers, baseline: baseline),
  );
}

Map<String, String> ensureStPresetDefaultOrder(
  Map<String, dynamic> root,
  Preset preset,
  Map<String, String> identifiers, {
  Preset? baseline,
}) {
  final selected = preset.promptOrders
      .where((group) => group.id == preset.defaultPromptOrderId)
      .firstOrNull;
  if (selected == null) return const {};
  final orders = (root['prompt_order'] as List?) ?? <dynamic>[];
  Map<String, dynamic>? orderFor(String owner) => orders
      .cast<Map<String, dynamic>>()
      .where((value) => '${value['character_id']}' == owner)
      .firstOrNull;
  final shared = orderFor('100001') ?? orderFor('100000');
  final target = orderFor(selected.ownerId ?? '100001');
  final previousDefault = baseline?.promptOrders
      .where((group) => group.id == baseline.defaultPromptOrderId)
      .firstOrNull;
  // 未编辑的合成默认组保持归档中缺少共享顺序的原始表达。
  if (shared == null &&
      selected.ownerId == null &&
      previousDefault?.ownerId == null &&
      previousDefault != null &&
      _sameEntries(previousDefault.entries, selected.entries)) {
    return const {};
  }
  final desired =
      target ??
      {
        'character_id': selected.ownerId ?? '100001',
        'order': [
          for (final entry in selected.entries)
            {
              'identifier': identifiers[entry.promptId],
              'enabled': entry.enabled,
            },
        ],
      };
  if (shared != null &&
      jsonEncode(shared['order']) == jsonEncode(desired['order'])) {
    return const {};
  }
  if (orderFor('100001') != null) _unsupported();
  orders.add({...desired, 'character_id': '100001'});
  root['prompt_order'] = orders;
  return selected.ownerId == null ? const {} : {'100001': selected.ownerId!};
}

bool _sameEntries(
  List<PresetPromptOrderEntry> a,
  List<PresetPromptOrderEntry> b,
) =>
    a.length == b.length &&
    Iterable.generate(a.length).every((i) => a[i] == b[i]);

/// Copy hints let the writer reuse opaque source fragments even when a shared
/// order is cloned under a new owner instead of edited in place.
final class StPresetMerge {
  const StPresetMerge(this.document, this.orderTemplates);

  final Map<String, dynamic> document;
  final Map<String, String> orderTemplates;
}

final class _Merge {
  _Merge(this.preset, this.baseline);

  final Preset preset;
  final StPresetProjection baseline;

  StPresetMerge apply() {
    final source = preset.stSource!;
    // baseline has already bounded and parsed this document; decode again so
    // that the returned mutable tree never aliases a retained projection.
    final root = StPresetDocument.readDocument(source);
    final definitions = root['prompts'] as List;
    final old = {
      for (final prompt in baseline.preset.prompts) prompt.id: prompt,
    };
    final current = {for (final prompt in preset.prompts) prompt.id: prompt};
    final identifiers = <String, String>{};
    final occupied = <String>{
      for (final item in definitions.whereType<Map<String, dynamic>>())
        if (item['identifier'] is String) item['identifier'] as String,
    };
    for (final owner in (root['prompt_order'] as List?) ?? const []) {
      for (final item in (owner as Map)['order'] as List) {
        occupied.add((item as Map)['identifier'] as String);
      }
    }
    for (final prompt in preset.prompts) {
      final previous = old[prompt.id];
      if (previous != null && previous.slot != prompt.slot) {
        _unsupported();
      }
      final identifier =
          baseline.identifiers[prompt.id] ??
          stPresetIdentifiers[prompt.slot] ??
          prompt.id;
      if (prompt.slot == null && stPresetSlots.containsKey(identifier)) {
        _unsupported();
      }
      if (previous == null && !occupied.add(identifier)) {
        // Never overwrite an archived marker or another unprojected prompt.
        _unsupported();
      }
      identifiers[prompt.id] = identifier;
      if (previous == null) {
        definitions.add(stPromptDocument(prompt, identifier));
      } else if (prompt != previous) {
        final matches = definitions
            .whereType<Map<String, dynamic>>()
            .where((item) => item['identifier'] == identifier)
            .toList();
        if (matches.length > 1) {
          _unsupported();
        }
        // Switch/order-only changes must not materialize missing definitions.
        if (_fieldsChanged(prompt, previous)) {
          final definition = matches.isEmpty
              ? stPromptDocument(prompt, identifier)
              : matches.single;
          if (matches.isEmpty) {
            definitions.add(definition);
          }
          _patchPrompt(definition, prompt, previous);
        }
      }
    }

    final orders = (root['prompt_order'] as List?) ?? <dynamic>[];
    final orderTemplates = <String, String>{};
    final selectedIndex = baseline.orderIndex;
    final existingIndex =
        selectedIndex != null &&
            (source.characterId == null ||
                '${(orders[selectedIndex] as Map)['character_id']}' ==
                    source.characterId)
        ? selectedIndex
        : null;
    for (final previous in old.values) {
      if (current.containsKey(previous.id)) {
        continue;
      }
      final identifier = baseline.identifiers[previous.id];
      if (identifier == null) {
        continue;
      }
      for (var index = 0; index < orders.length; index++) {
        if (index != existingIndex &&
            ((orders[index] as Map)['order'] as List).any(
              (item) => (item as Map)['identifier'] == identifier,
            )) {
          // Deleting a globally defined prompt used by another owner cannot
          // be expressed as a lossless owner-local deletion in ST.
          _unsupported();
        }
      }
      definitions.removeWhere(
        (item) => item is Map && item['identifier'] == identifier,
      );
    }

    final reordered = !_sameIds(baseline.preset.prompts, preset.prompts);
    final toggled = preset.prompts.any(
      (prompt) => old[prompt.id]?.enabled != prompt.enabled,
    );
    if (reordered || toggled) {
      final Map<String, dynamic> owner;
      if (existingIndex != null) {
        owner = orders[existingIndex] as Map<String, dynamic>;
      } else {
        // Editing a fallback creates a private order rather than changing the
        // shared order used by all the other characters.
        owner = {
          'character_id': source.characterId ?? 100001,
          'order': selectedIndex == null
              ? <dynamic>[]
              : [
                  for (final item
                      in (orders[selectedIndex] as Map)['order'] as List)
                    Map<String, dynamic>.from(item as Map),
                ],
        };
        if (selectedIndex != null) {
          orderTemplates['${owner['character_id']}'] =
              '${(orders[selectedIndex] as Map)['character_id']}';
        }
        orders.add(owner);
        root['prompt_order'] = orders;
      }
      final entries = owner['order'] as List;
      final byIdentifier = <String, Map<String, dynamic>>{};
      for (final item in entries.cast<Map<String, dynamic>>()) {
        final identifier = item['identifier'] as String;
        if (byIdentifier.containsKey(identifier)) {
          _unsupported();
        }
        byIdentifier[identifier] = item;
      }
      Map<String, dynamic> entry(PresetPrompt prompt) {
        final identifier = identifiers[prompt.id]!;
        final result =
            byIdentifier[identifier] ??
            <String, dynamic>{
              'identifier': identifier,
              'enabled': prompt.enabled,
            };
        if (old[prompt.id]?.enabled != prompt.enabled) {
          result['enabled'] = prompt.enabled;
        }
        return result;
      }

      if (reordered) {
        final known = baseline.identifiers.values.whereType<String>().toSet();
        final pending = preset.prompts.map(entry).iterator;
        final replacement = <dynamic>[];
        for (final item in entries.cast<Map<String, dynamic>>()) {
          if (known.contains(item['identifier'])) {
            if (pending.moveNext()) {
              replacement.add(pending.current);
            }
          } else {
            replacement.add(item);
          }
        }
        while (pending.moveNext()) {
          replacement.add(pending.current);
        }
        owner['order'] = replacement;
      } else {
        for (final prompt in preset.prompts) {
          if (old[prompt.id]?.enabled != prompt.enabled) {
            final replacement = entry(prompt);
            if (!byIdentifier.containsKey(identifiers[prompt.id])) {
              entries.add(replacement);
            }
          }
        }
      }
    }
    _patchPresetSettings(root, preset, baseline.preset);
    return StPresetMerge(root, orderTemplates);
  }
}

void _patchPresetSettings(
  Map<String, dynamic> root,
  Preset preset,
  Preset previous,
) {
  void set(String key, Object? value, Object? before) {
    if (value != before) {
      if (value == null) {
        root.remove(key);
      } else {
        root[key] = value;
      }
    }
  }

  set('new_chat_prompt', preset.newChatPrompt, previous.newChatPrompt);
  set(
    'new_example_chat_prompt',
    preset.newExampleChatPrompt,
    previous.newExampleChatPrompt,
  );
  set(
    'squash_system_messages',
    preset.squashSystemMessages,
    previous.squashSystemMessages,
  );
  set(
    'temperature',
    preset.sampling.temperature,
    previous.sampling.temperature,
  );
  set('top_p', preset.sampling.topP, previous.sampling.topP);
  set(
    'frequency_penalty',
    preset.sampling.frequencyPenalty,
    previous.sampling.frequencyPenalty,
  );
  set(
    'presence_penalty',
    preset.sampling.presencePenalty,
    previous.sampling.presencePenalty,
  );
  set(
    'openai_max_tokens',
    preset.sampling.maxTokens,
    previous.sampling.maxTokens,
  );
  set('openai_max_context', preset.contextTokens, previous.contextTokens);
  set('top_k', preset.sampling.topK, previous.sampling.topK);
  set('min_p', preset.sampling.minP, previous.sampling.minP);
  set(
    'repetition_penalty',
    preset.sampling.repetitionPenalty,
    previous.sampling.repetitionPenalty,
  );
  set('seed', preset.sampling.seed, previous.sampling.seed);
  if (!_sameStop(preset.sampling.stop, previous.sampling.stop)) {
    set(stPresetStopKey(root), preset.sampling.stop, previous.sampling.stop);
  }
}

bool _sameStop(List<String>? a, List<String>? b) => a == null || b == null
    ? a == b
    : a.length == b.length &&
          [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((v) => v);

bool _fieldsChanged(PresetPrompt prompt, PresetPrompt previous) =>
    prompt.name != previous.name ||
    prompt.role != previous.role ||
    prompt.content != previous.content ||
    prompt.depth != previous.depth ||
    prompt.order != previous.order ||
    prompt.cardOverride != previous.cardOverride ||
    prompt.generationTriggers != previous.generationTriggers;

void _patchPrompt(
  Map<String, dynamic> definition,
  PresetPrompt prompt,
  PresetPrompt previous,
) {
  if (prompt.name != previous.name) {
    definition['name'] = prompt.name;
  }
  if (prompt.role != previous.role) {
    definition['role'] = prompt.role.name;
  }
  if (prompt.content != previous.content) {
    if (!prompt.hasContent) {
      _unsupported();
    }
    definition['content'] = prompt.content;
  }
  if (prompt.depth != previous.depth) {
    definition['injection_position'] = prompt.depth == null ? 0 : 1;
    if (prompt.depth == null) {
      definition.remove('injection_depth');
    } else {
      definition['injection_depth'] = prompt.depth;
    }
  }
  if (prompt.order != previous.order) {
    definition['injection_order'] = prompt.order;
  }
  if (prompt.cardOverride != previous.cardOverride) {
    definition['forbid_overrides'] = !prompt.cardOverride;
  }
  if (prompt.generationTriggers != previous.generationTriggers) {
    final triggers = prompt.generationTriggers;
    final original = definition['injection_trigger'];
    definition['injection_trigger'] = [
      // Editing known choices preserves other ST modes. Only explicitly
      // removing the restriction replaces the entire list with a wildcard.
      if (!triggers.isUnrestricted && original is List)
        for (final value in original)
          if (!stPresetGenerationModes.containsKey(value)) value,
      ...stPresetTriggerNames(triggers),
    ];
  }
}

bool _sameIds(List<PresetPrompt> a, List<PresetPrompt> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var index = 0; index < a.length; index++) {
    if (a[index].id != b[index].id) {
      return false;
    }
  }
  return true;
}

Never _unsupported() =>
    throw const ResourceExportException(ResourceExportIssue.unsupported);

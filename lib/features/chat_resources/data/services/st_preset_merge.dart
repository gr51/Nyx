// 对照导入基线回写 Nyx 编辑，仅修改对应 ST 字段及选中角色的顺序。
import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_export_repository.dart';
import 'st_preset_document.dart';
import 'st_preset_fields.dart';
import 'st_preset_projection.dart';

StPresetMerge mergeStPreset(Preset preset) {
  final source = preset.stSource;
  if (source == null) {
    _unsupported();
  }
  final baseline = StPresetDocument.baseline(source);
  return _Merge(preset, baseline).apply();
}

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
    final old = {for (final prompt in baseline.preset.prompts) prompt.id: prompt};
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
      final identifier = baseline.identifiers[prompt.id] ??
          stPresetIdentifiers[prompt.slot] ?? prompt.id;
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
        final matches = definitions.whereType<Map<String, dynamic>>()
            .where((item) => item['identifier'] == identifier).toList();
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
    final existingIndex = selectedIndex != null &&
        (source.characterId == null ||
            '${(orders[selectedIndex] as Map)['character_id']}' == source.characterId)
        ? selectedIndex : null;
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
          'order': selectedIndex == null ? <dynamic>[] : [
            for (final item in (orders[selectedIndex] as Map)['order'] as List)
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
        final result = byIdentifier[identifier] ?? <String, dynamic>{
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
    _patchSettings(root);
    return StPresetMerge(root, orderTemplates);
  }

  void _patchSettings(Map<String, dynamic> root) {
    final previous = baseline.preset;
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
    set('new_example_chat_prompt', preset.newExampleChatPrompt, previous.newExampleChatPrompt);
    set('squash_system_messages', preset.squashSystemMessages, previous.squashSystemMessages);
    set('temperature', preset.sampling.temperature, previous.sampling.temperature);
    set('top_p', preset.sampling.topP, previous.sampling.topP);
    set('frequency_penalty', preset.sampling.frequencyPenalty, previous.sampling.frequencyPenalty);
    set('presence_penalty', preset.sampling.presencePenalty, previous.sampling.presencePenalty);
    set('openai_max_tokens', preset.sampling.maxTokens, previous.sampling.maxTokens);
    set('openai_max_context', preset.contextTokens, previous.contextTokens);
    set('top_k', preset.sampling.topK, previous.sampling.topK);
    set('min_p', preset.sampling.minP, previous.sampling.minP);
    set('repetition_penalty', preset.sampling.repetitionPenalty, previous.sampling.repetitionPenalty);
    set('seed', preset.sampling.seed, previous.sampling.seed);
    if (!_sameStop(preset.sampling.stop, previous.sampling.stop)) {
      set(stPresetStopKey(root), preset.sampling.stop, previous.sampling.stop);
    }
  }

  static bool _sameStop(List<String>? a, List<String>? b) =>
      a == null || b == null
          ? a == b
          : a.length == b.length &&
                [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((v) => v);
}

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

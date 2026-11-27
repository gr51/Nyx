// 用独立且可重复的上下文试算世界书草稿，不连接真实会话或持久化。
import 'dart:math';

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';

import '../models/activated_lore.dart';
import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';
import '../models/worldbook_character_filter.dart';
import '../models/worldbook_entry.dart';
import 'worldbook_activation.dart';
import 'worldbook_rules.dart';

enum WorldbookTrialFailureKind {
  emptySample,
  sampleTooLarge,
  invalidBook,
  bookTooLarge,
  expansionTooLarge,
  cancelled,
  timeout,
  unavailable,
}

final class WorldbookTrialFailure implements Exception {
  const WorldbookTrialFailure(this.kind);
  final WorldbookTrialFailureKind kind;
}

final class WorldbookTrialResult {
  WorldbookTrialResult({
    required this.lore,
    required List<WorldbookEntry> entries,
    required this.usedCharacters,
    required this.messageCount,
  }) : entries = List.unmodifiable(entries);
  final ActivatedLore lore;
  final List<WorldbookEntry> entries;
  final int usedCharacters;
  final int messageCount;
  int get injectedCharacters => [
    lore.before.join('\n'),
    lore.after.join('\n'),
    lore.examplesTop.join('\n'),
    lore.examplesBottom.join('\n'),
    ...lore.atDepth.map((block) => block.text),
  ].fold(0, (total, text) => total + text.length);
}

abstract interface class WorldbookTrialRunner {
  Future<WorldbookTrialResult> run(Worldbook book, String sample);
  void cancel();
  void close();
}

/// An offline runner that can also supply an explicit simulated character.
abstract interface class WorldbookCharacterTrialRunner
    implements WorldbookTrialRunner {
  @override
  Future<WorldbookTrialResult> run(
    Worldbook book,
    String sample, {
    WorldbookCharacterContext? character,
  });
}

abstract final class WorldbookTrial {
  static const settings = WorldbookScanSettings();
  static const maxExpandedCharacters = ResourceCatalogLimits.worldbookContent;

  static WorldbookTrialResult evaluate(
    Worldbook book,
    String sample, {
    WorldbookCharacterContext? character,
  }) {
    if (sample.length > ResourceCatalogLimits.sample) {
      throw const WorldbookTrialFailure(
        WorldbookTrialFailureKind.sampleTooLarge,
      );
    }
    if (sample.trim().isEmpty) {
      throw const WorldbookTrialFailure(WorldbookTrialFailureKind.emptySample);
    }
    switch (checkWorldbook(book)) {
      case WorldbookProblem.invalid:
        throw const WorldbookTrialFailure(
          WorldbookTrialFailureKind.invalidBook,
        );
      case WorldbookProblem.tooLarge:
        throw const WorldbookTrialFailure(
          WorldbookTrialFailureKind.bookTooLarge,
        );
      case null:
        break;
    }
    final messages = sample
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final macros = MacroContext(
      charName: character == null || character.name.isEmpty
          ? '角色' : character.name,
      userName: '用户',
      now: () => DateTime.utc(2000, 1, 1),
      stableSeed: 'worldbook-trial',
      repeatable: true,
    );
    final entries = <WorldbookEntry>[];
    var usedCharacters = 0;
    var expandedCharacters = 0;
    final lore = activateWorldbooks(
      books: [book],
      messages: messages,
      character: character,
      settings: settings,
      expand: (text) {
        final expanded = expandMacros(text, macros, outlets: const {});
        expandedCharacters += expanded.length;
        if (expandedCharacters > maxExpandedCharacters) {
          throw const WorldbookTrialFailure(
            WorldbookTrialFailureKind.expansionTooLarge,
          );
        }
        return expanded;
      },
      random: Random(0),
      onActivated: (entry, text) {
        entries.add(entry);
        usedCharacters += text.length + 1;
      },
    );
    return WorldbookTrialResult(
      lore: lore,
      entries: entries,
      usedCharacters: usedCharacters,
      messageCount: messages.length,
    );
  }
}

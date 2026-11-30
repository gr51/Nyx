// 用独立且可重复的上下文试算世界书草稿，保留生产扫描配置与分词器诊断。
import 'dart:math';

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';

import '../models/activated_lore.dart';
import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';
import '../models/worldbook_book_setting.dart';
import '../models/worldbook_character_filter.dart';
import '../models/worldbook_entry.dart';
import 'regex_matcher.dart';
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
    this.scanSettings = const WorldbookScanSettings(),
    this.bookSettings = const WorldbookBookSettings.defaults(),
    this.tokenizerAvailable = false,
    List<WorldbookBookSetting> unappliedBookSettings = const [],
    Iterable<String> unappliedTokenBudgetBookIds = const [],
  }) : entries = List.unmodifiable(entries),
       unappliedBookSettings = List.unmodifiable(unappliedBookSettings),
       unappliedTokenBudgetBookIds = Set.unmodifiable(
         unappliedTokenBudgetBookIds,
       );
  final ActivatedLore lore;
  final List<WorldbookEntry> entries;
  final WorldbookScanSettings scanSettings;
  final WorldbookBookSettings bookSettings;

  /// 仅表示本次显式注入了匹配分词器，字符统计不参与该状态判断。
  final bool tokenizerAvailable;

  /// 仅用于说明原书与实际试算的差异，不参与扫描或预算计算。
  final List<WorldbookBookSetting> unappliedBookSettings;

  /// 原样保留生产扫描返回的无匹配分词器诊断。
  final Set<String> unappliedTokenBudgetBookIds;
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
    WorldbookScanSettings scanSettings = settings,
    WorldbookTokenizer? tokenizer,
    List<WorldbookBookSetting> unappliedBookSettings = const [],
  }) {
    final trial = _WorldbookTrialEvaluation(book, sample, character);
    final activation = evaluateWorldbooks(
      books: [book],
      messages: trial.messages,
      character: character,
      settings: scanSettings,
      tokenizer: tokenizer,
      expand: trial.expand,
      random: Random(0),
      onActivated: trial.onActivated,
    );
    return trial.result(activation, scanSettings, tokenizer, unappliedBookSettings);
  }

  /// 生产试运行使用异步扫描，正则关键词与正常生成共享同一匹配合同。
  static Future<WorldbookTrialResult> evaluateAsync(
    Worldbook book,
    String sample, {
    required RegexMatcher regexMatcher,
    WorldbookCharacterContext? character,
    WorldbookScanSettings scanSettings = settings,
    WorldbookTokenizer? tokenizer,
    List<WorldbookBookSetting> unappliedBookSettings = const [],
  }) async {
    final trial = _WorldbookTrialEvaluation(book, sample, character);
    final activation = await evaluateWorldbooksAsync(
      books: [book],
      messages: trial.messages,
      character: character,
      settings: scanSettings,
      tokenizer: tokenizer,
      regexMatcher: regexMatcher,
      expand: trial.expand,
      random: Random(0),
      onActivated: trial.onActivated,
    );
    return trial.result(activation, scanSettings, tokenizer, unappliedBookSettings);
  }
}

final class _WorldbookTrialEvaluation {
  _WorldbookTrialEvaluation(this.book, String sample,
      WorldbookCharacterContext? character) {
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
    messages = sample
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    macros = MacroContext(
      charName: character == null || character.name.isEmpty
          ? '角色' : character.name,
      userName: '用户',
      now: () => DateTime.utc(2000, 1, 1),
      stableSeed: 'worldbook-trial',
      repeatable: true,
    );
  }

  final Worldbook book;
  late final List<String> messages;
  late final MacroContext macros;
  final entries = <WorldbookEntry>[];
  var usedCharacters = 0;
  var expandedCharacters = 0;

  String expand(String text) {
    final expanded = expandMacros(text, macros, outlets: const {});
    expandedCharacters += expanded.length;
    if (expandedCharacters > WorldbookTrial.maxExpandedCharacters) {
      throw const WorldbookTrialFailure(
        WorldbookTrialFailureKind.expansionTooLarge,
      );
    }
    return expanded;
  }

  void onActivated(WorldbookEntry entry, String text) {
    entries.add(entry);
    usedCharacters += text.length + 1;
  }

  WorldbookTrialResult result(
    WorldbookActivationResult activation,
    WorldbookScanSettings scanSettings,
    WorldbookTokenizer? tokenizer,
    List<WorldbookBookSetting> unappliedBookSettings,
  ) => WorldbookTrialResult(
      lore: activation.lore,
      entries: entries,
      usedCharacters: usedCharacters,
      messageCount: messages.length,
      scanSettings: scanSettings,
      bookSettings: book.source?.bookSettings ??
          const WorldbookBookSettings.defaults(),
      tokenizerAvailable: tokenizer != null,
      unappliedTokenBudgetBookIds: activation.unappliedTokenBudgetBookIds,
      unappliedBookSettings: {
        ...unappliedBookSettings,
        if (activation.unappliedTokenBudgetBookIds.contains(book.id))
          WorldbookBookSetting.tokenBudget,
      }.toList(),
    );
}

// 定义纯文本短语交换预览及被拒绝的条目原因，不携带自动执行授权或会话绑定。
import 'resource_catalog_snapshot.dart';

final class QuickPhraseImportPreview {
  QuickPhraseImportPreview({
    required Iterable<QuickPhrase> phrases,
    Iterable<String> skipped = const [],
    this.isCurrent,
  }) : phrases = List.unmodifiable(phrases),
       skipped = List.unmodifiable(skipped);
  final List<QuickPhrase> phrases;
  final List<String> skipped;
  final bool Function()? isCurrent;
}

enum QuickPhraseExchangeIssue {
  invalid,
  unsupported,
  tooLarge,
  unsafe,
  unreadable,
}

final class QuickPhraseExchangeException implements Exception {
  const QuickPhraseExchangeException(this.issue);
  final QuickPhraseExchangeIssue issue;
}

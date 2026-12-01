// 将实际候选的世界书分词绑定复用为正文计量，并对无绑定候选明确保留估算。
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_tokenizer.dart';

TextTokenCounter chatTokenCounter(WorldbookTokenizer? tokenizer) =>
    tokenizer == null
    ? const EstimatedTextTokenCounter()
    : _BoundTextTokenCounter(tokenizer);

final class _BoundTextTokenCounter implements TextTokenCounter {
  const _BoundTextTokenCounter(this.tokenizer);
  final WorldbookTokenizer tokenizer;

  @override
  bool get isExact => true;

  @override
  TokenCount count(String text) =>
      TokenCount(tokenizer.countTokens(text), isExact: true);
}

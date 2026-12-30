// 统一文本与请求计量，区分真实正文分词和包含固定消息开销的请求估算。
import 'token_estimator.dart';

final class TokenCount {
  const TokenCount(this.value, {required this.isExact});
  final int value;
  final bool isExact;
}

abstract interface class TextTokenCounter {
  /// 计量来源是否来自真实词表；空文本也应据此返回同一结论。
  bool get isExact;

  TokenCount count(String text);
}

final class EstimatedTextTokenCounter implements TextTokenCounter {
  const EstimatedTextTokenCounter();

  @override
  bool get isExact => false;

  @override
  TokenCount count(String text) =>
      TokenCount(estimateTokens(text), isExact: false);
}

/// 消息包装仍是预留开销，不能把真实正文计数宣称为服务端请求精确用量。
final class RequestTokenCount {
  const RequestTokenCount({required this.total, required this.content});

  /// 含每条消息包装与请求收尾的保守总量，始终标记为估算。
  final TokenCount total;

  /// 正文计数；全部消息由真实分词器计量时为精确。
  final TokenCount content;
}

RequestTokenCount countRequestTokens(
  Iterable<String> contents, {
  TextTokenCounter counter = const EstimatedTextTokenCounter(),
}) {
  var total = chatRequestTokenOverhead;
  var content = 0;
  var exact = counter.isExact;
  for (final text in contents) {
    final counted = counter.count(text);
    total += counted.value + chatMessageTokenOverhead;
    content += counted.value;
    exact = exact && counted.isExact;
  }
  return RequestTokenCount(
    total: TokenCount(total, isExact: false),
    content: TokenCount(content, isExact: exact),
  );
}

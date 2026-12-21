// 按 OpenAI 高细节图片的缩放与分块规则估算输入 token，图片计数始终是估算值。
import 'dart:math' as math;

import 'package:nyx/domain/services/text_token_counter.dart';
import '../models/chat_message.dart';

/// 默认使用 GPT-4o/4.1 高细节规则；模型别名不明时不声称精确计费。
int estimateOpenAiImageTokens(int width, int height, {String modelId = ''}) {
  if (width <= 0 || height <= 0) return 0;
  if (modelId.startsWith('gpt-4.1-mini') || modelId.startsWith('gpt-4.1-nano')) {
    var w = width.toDouble(), h = height.toDouble();
    if ((w / 32).ceil() * (h / 32).ceil() > 1536) {
      final ratio = math.sqrt(1536 * 32 * 32 / (w * h));
      w *= ratio; h *= ratio;
      final adjust = math.min((w / 32).floor() / (w / 32),
          (h / 32).floor() / (h / 32));
      w *= adjust; h *= adjust;
    }
    final multiplier = modelId.startsWith('gpt-4.1-nano') ? 2.46 : 1.62;
    return (math.min(1536, (w / 32).ceil() * (h / 32).ceil()) * multiplier).ceil();
  }
  var w = width.toDouble(), h = height.toDouble();
  final scale = math.min(1.0, 2048 / math.max(w, h));
  w *= scale; h *= scale;
  final shortSide = math.min(1.0, 768 / math.min(w, h));
  w *= shortSide; h *= shortSide;
  final tiles = (w / 512).ceil() * (h / 512).ceil();
  return modelId.startsWith('gpt-4o-mini') ? 2833 + 5667 * tiles : 85 + 170 * tiles;
}

RequestTokenCount countChatMessageTokens(Iterable<ChatMessage> messages, {
  TextTokenCounter counter = const EstimatedTextTokenCounter(),
  String imageModelId = '',
}) {
  final list = messages.toList(growable: false);
  final text = countRequestTokens(list.map((m) => m.content), counter: counter);
  var images = 0;
  for (final message in list) {
    for (final image in message.images) {
      images += estimateOpenAiImageTokens(image.width, image.height, modelId: imageModelId);
    }
  }
  return RequestTokenCount(
    total: TokenCount(text.total.value + images, isExact: false),
    content: TokenCount(text.content.value + images,
        isExact: text.content.isExact && list.every((m) => m.images.isEmpty)),
  );
}

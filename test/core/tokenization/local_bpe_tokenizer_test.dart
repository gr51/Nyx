// 验证内置两套词表与官方 tiktoken 的固定语料一致，并保留正文精确与请求估算的区别。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/tokenization/local_bpe_tokenizer.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/domain/services/token_estimator.dart';
import 'package:nyx/features/stories/domain/services/chat_token_counter.dart';

void main() {
  final samples = jsonDecode(_samples) as Map<String, dynamic>;
  for (final encoding in ['o200k_base', 'cl100k_base']) {
    final tokenizer = LocalBpeTokenizer(
      encoding,
      File('assets/tokenizers/$encoding.tiktoken').readAsStringSync(),
    );
    group(encoding, () {
      for (final entry in samples.entries) {
        test('official tiktoken reference: ${entry.key}', () {
          final data = entry.value as Map<String, dynamic>;
          final text = data['text'] as String;
          expect(tokenizer.countTokens(text), data[encoding]);
          expect(tokenizer.count(text).value, data[encoding]);
          expect(tokenizer.count(text).isExact, isTrue);
        });
      }
      test('empty content and cached requests preserve exactness', () {
        expect(tokenizer.isExact, isTrue);
        expect(tokenizer.countTokens(''), 0);
        final empty = countRequestTokens(const [], counter: tokenizer);
        expect(empty.content.value, 0);
        expect(empty.content.isExact, isTrue);
        expect(empty.total.isExact, isFalse);
        final request = countRequestTokens(['Hello', '世界'], counter: tokenizer);
        expect(request.content.isExact, isTrue);
        expect(request.total.isExact, isFalse);
        expect(
          request.total.value,
          request.content.value +
              2 * chatMessageTokenOverhead +
              chatRequestTokenOverhead,
        );
        final bound = chatTokenCounter(tokenizer);
        expect(bound.isExact, isTrue);
        expect(bound.count('Hello').value, tokenizer.countTokens('Hello'));
      });
    });
  }
  test(
    'unbound models retain the existing estimate and never claim exactness',
    () {
      final counter = chatTokenCounter(null);
      expect(counter.isExact, isFalse);
      expect(counter.count('你好 world').value, estimateTokens('你好 world'));
      final empty = countRequestTokens(const [], counter: counter);
      expect(empty.content.isExact, isFalse);
      final request = countRequestTokens(['你好 world'], counter: counter);
      expect(request.content.isExact, isFalse);
      expect(request.total.isExact, isFalse);
      expect(request.total.value, estimateRequestTokens(['你好 world']));
    },
  );
}

// 由官方 tiktoken encode_ordinary 生成；不依赖网络或 Python 即可执行回归。
const _samples = r'''{
  "english": {
    "text": "Hello world. The quick brown fox jumps over the lazy dog; it's a fine day, isn't it?",
    "o200k_base": 21,
    "cl100k_base": 23
  },
  "contractions": {
    "text": "I'd've said he's right, they'll see we're here and you're done.",
    "o200k_base": 14,
    "cl100k_base": 19
  },
  "chinese": {
    "text": "这是一个用于验证分词器的中文句子，包含标点符号、数字１２３和全角字符。",
    "o200k_base": 26,
    "cl100k_base": 33
  },
  "japanese": {
    "text": "吾輩は猫である。名前はまだ無い。どこで生れたかとんと見当がつかぬ。",
    "o200k_base": 32,
    "cl100k_base": 39
  },
  "korean": {
    "text": "안녕하세요. 이것은 한국어 문장입니다. 토큰 계산을 확인합니다.",
    "o200k_base": 18,
    "cl100k_base": 29
  },
  "emoji": {
    "text": "Good morning 🌞🚀 emoji family 👨‍👩‍👧‍👦 and flags 🇨🇳🇺🇸 done 👍🏽",
    "o200k_base": 33,
    "cl100k_base": 47
  },
  "code": {
    "text": "final class Foo<T> {\n  const Foo(this.value);\n  final T value;\n  @override\n  String toString() => 'Foo($value)';\n}\n",
    "o200k_base": 33,
    "cl100k_base": 32
  },
  "python": {
    "text": "def f(x: int) -> int:\n    return sum(i * i for i in range(x))\n",
    "o200k_base": 21,
    "cl100k_base": 21
  },
  "numbers": {
    "text": "12345 6,789 0.5 3.14159 2024-12-01T10:00:00Z 100% $42 #7",
    "o200k_base": 36,
    "cl100k_base": 36
  },
  "whitespace": {
    "text": "a    b\t\tc\n\n\n   d\r\ne\f\u000bg",
    "o200k_base": 13,
    "cl100k_base": 13
  },
  "unicode_spaces": {
    "text": "a bc d e f　g﻿h",
    "o200k_base": 18,
    "cl100k_base": 20
  },
  "markdown": {
    "text": "# Title\n\n- item **bold** and _italic_\n- `code` [link](https://example.com)\n\n> quote\n",
    "o200k_base": 27,
    "cl100k_base": 27
  },
  "mixed": {
    "text": "用户: 请解释什么是 token。\n助手: A token is a unit of text. 比如「你好」通常占 1-3 个 token。🦉",
    "o200k_base": 35,
    "cl100k_base": 47
  },
  "combining": {
    "text": "é ä ñ ก้ कि",
    "o200k_base": 8,
    "cl100k_base": 12
  },
  "longword": {
    "text": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "o200k_base": 38,
    "cl100k_base": 38
  },
  "cjk_long": {
    "text": "汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试汉字测试",
    "o200k_base": 120,
    "cl100k_base": 160
  },
  "repeated_ws": {
    "text": "                                                                                                                                                                                                        x",
    "o200k_base": 3,
    "cl100k_base": 3
  },
  "tabs": {
    "text": "\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\t\tend",
    "o200k_base": 4,
    "cl100k_base": 4
  },
  "quotes": {
    "text": "\"double\" 'single' “curly” «guillemets» — dash … ellipsis",
    "o200k_base": 21,
    "cl100k_base": 21
  },
  "symbols": {
    "text": "¡¿™©®°±×÷µΩ≈≤≥ Москва Ελλάδα العربية עברית",
    "o200k_base": 19,
    "cl100k_base": 41
  }
}''';

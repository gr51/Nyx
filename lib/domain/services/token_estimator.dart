// 对文本进行保守、无资源的词元估算，供本地预算和预览统计共用。
/// Approximate token counts conservatively without loading a tokenizer.
///
/// ASCII words are counted at four code units per token, CJK text at one code
/// point per token, and every other non-ASCII character at two code points per
/// token. Whitespace is free. Supplementary emoji cost two tokens each.
int estimateTokens(String text) {
  if (text.isEmpty) {
    return 0;
  }
  var tokens = 0;
  var asciiWord = 0;
  var wide = 0;
  var other = 0;

  void flush() {
    if (asciiWord > 0) {
      tokens += (asciiWord + 3) ~/ 4;
      asciiWord = 0;
    }
    if (wide > 0) {
      tokens += wide;
      wide = 0;
    }
    if (other > 0) {
      tokens += (other + 1) ~/ 2;
      other = 0;
    }
  }

  for (final rune in text.runes) {
    if (_isAsciiLetterOrDigit(rune)) {
      if (wide > 0 || other > 0) flush();
      asciiWord++;
    } else if (_isCjkOrHangul(rune)) {
      if (asciiWord > 0 || other > 0) flush();
      wide++;
    } else if (rune > 0xffff) {
      if (asciiWord > 0 || wide > 0 || other > 0) flush();
      tokens += emojiTokenOverhead;
    } else if (rune == 0x20 ||
        rune == 0x09 ||
        rune == 0x0a ||
        rune == 0x0d) {
      flush();
    } else if (rune < 0x80) {
      if (asciiWord > 0 || wide > 0 || other > 0) flush();
      tokens += punctuationTokenOverhead;
    } else {
      if (asciiWord > 0 || wide > 0) flush();
      other++;
    }
  }
  flush();
  return tokens;
}

/// Fixed per-message structural allowance, including the role and JSON shape.
const chatMessageTokenOverhead = 4;

/// Fixed whole-request allowance for framing and transport metadata.
const chatRequestTokenOverhead = 3;

/// Supplementary emoji and similar code points are often tokenized split.
const emojiTokenOverhead = 2;

/// Punctuation and symbols generally survive as a token of their own.
const punctuationTokenOverhead = 1;

/// Estimates one message's content and its structural allowance.
int estimateMessageTokens(String content) =>
    estimateTokens(content) + chatMessageTokenOverhead;

/// Estimates a complete request's content and framing allowance.
int estimateRequestTokens(Iterable<String> contents) {
  var tokens = chatRequestTokenOverhead;
  for (final content in contents) {
    tokens += estimateMessageTokens(content);
  }
  return tokens;
}

bool _isAsciiLetterOrDigit(int rune) =>
    rune >= 0x30 && rune <= 0x39 ||
    rune >= 0x41 && rune <= 0x5a ||
    rune >= 0x61 && rune <= 0x7a;

bool _isCjkOrHangul(int rune) =>
    rune >= 0x3000 && rune <= 0x30ff ||
    rune >= 0x3130 && rune <= 0x318f ||
    rune >= 0x3400 && rune <= 0x4dbf ||
    rune >= 0x4e00 && rune <= 0x9fff ||
    rune >= 0xac00 && rune <= 0xd7af ||
    rune >= 0xf900 && rune <= 0xfaff ||
    rune >= 0x20000 && rune <= 0x323af;

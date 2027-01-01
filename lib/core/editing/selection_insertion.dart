// 在有效选区插入文本，拒绝组合输入、越界位置和超长结果。
import 'package:flutter/services.dart';

TextEditingValue? insertAtSelection(
  TextEditingValue value,
  String insertion, {
  int? maxLength,
}) {
  final selection = value.selection;
  if (!selection.isValid ||
      selection.end > value.text.length ||
      !value.composing.isCollapsed) {
    return null;
  }
  final text = value.text.replaceRange(
    selection.start,
    selection.end,
    insertion,
  );
  if (maxLength != null && text.length > maxLength) return null;
  return value.copyWith(
    text: text,
    selection: TextSelection.collapsed(
      offset: selection.start + insertion.length,
    ),
    composing: TextRange.empty,
  );
}

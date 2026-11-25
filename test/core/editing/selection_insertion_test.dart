// 验证宏插入选区、输入法组合与长度边界，不执行宏展开。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/editing/selection_insertion.dart';
void main(){
  test('选区替换保留周围正文并移动光标',(){const value=TextEditingValue(text:'甲乙丙',selection:TextSelection(baseOffset:1,extentOffset:2));final next=insertAtSelection(value,'{{char}}');expect(next!.text,'甲{{char}}丙');expect(next.selection.baseOffset,9);});
  test('组合输入、无效选区和超长结果拒绝',(){const composing=TextEditingValue(text:'abc',selection:TextSelection.collapsed(offset:3),composing:TextRange(start:0,end:3));expect(insertAtSelection(composing,'{{char}}'),isNull);expect(insertAtSelection(const TextEditingValue(text:'abc'),'x'),isNull);expect(insertAtSelection(const TextEditingValue(text:'abc',selection:TextSelection.collapsed(offset:3)),'x',maxLength:3),isNull);});
}

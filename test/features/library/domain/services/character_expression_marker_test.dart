// 验证回复表情标记的解析、剥离与流式残缺标记处理。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/services/character_expression_marker.dart';

void main() {
  test('解析方括号与标签两种显式标记', () {
    expect(parseCharacterExpressionMarker('[expression:joy] 你好'), 'joy');
    expect(
      parseCharacterExpressionMarker('<expression>sadness</expression>你好'),
      'sadness',
    );
    expect(parseCharacterExpressionMarker('[emotion: 害羞]你好'), 'embarrassment');
    expect(parseCharacterExpressionMarker('没有标记'), isNull);
    expect(parseCharacterExpressionMarker('[expression:unknown-label]'), isNull);
  });

  test('多条标记以最后一条为准', () {
    expect(
      parseCharacterExpressionMarker('[expression:joy]后[expression:anger]'),
      'anger',
    );
  });

  test('显示正文剥离标记且不留空行', () {
    expect(stripCharacterExpressionMarkers('[expression:joy]\n你好'), '你好');
    expect(
      stripCharacterExpressionMarkers('第一行\n[expression:joy]\n第二行'),
      '第一行\n第二行',
    );
    expect(
      stripCharacterExpressionMarkers('你好<expression>joy</expression>世界'),
      '你好世界',
    );
    expect(stripCharacterExpressionMarkers('原文不变'), '原文不变');
  });

  test('流式输出隐藏尚未写完的标记前缀', () {
    expect(
      stripCharacterExpressionMarkers('你好 [expr', streaming: true),
      '你好',
    );
    expect(
      stripCharacterExpressionMarkers('你好 <expression>jo', streaming: true),
      '你好',
    );
    expect(
      stripCharacterExpressionMarkers('你好 [普通引用', streaming: true),
      '你好 [普通引用',
    );
    expect(
      stripCharacterExpressionMarkers('你好 <表达', streaming: true),
      '你好 <表达',
    );
  });
}

// 验证独立消息投影的 render depth、完整文档筛选和数量边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';

void main() {
  test('render depth selects the latest messages and only complete documents', () {
    final projection = CompatibilityProjection(
      renderDepth: 2,
      messages: [
        CompatibilityMessage(id: 'old', text: '<html><head></head><body>a</body></html>'),
        CompatibilityMessage(id: 'plain', text: 'plain'),
        CompatibilityMessage(id: 'recent', text: '<html><head></head><body>b</body></html>'),
      ],
    );
    expect(projection.frames.map((frame) => frame.messageId), ['recent']);
    expect(CompatibilityProjection(renderDepth: 0, messages: projection.messages).frames,
        isEmpty);
    expect(projection.frames.single.toString(), isNot(contains('<html>')));
  });

  test('rejects duplicate identities, invalid depth and excessive messages', () {
    final message = CompatibilityMessage(id: 'same', text: 'x');
    expect(() => CompatibilityProjection(renderDepth: 17, messages: [message]),
        throwsA(isA<CompatibilityException>()));
    expect(
      () => CompatibilityProjection(messages: [
        message, CompatibilityMessage(id: 'same', text: 'y'),
      ]),
      throwsA(isA<CompatibilityException>()),
    );
    expect(
      () => CompatibilityProjection(messages: [
        for (var index = 0; index < 129; index++)
          CompatibilityMessage(id: 'm$index', text: ''),
      ]),
      throwsA(isA<CompatibilityException>()),
    );
  });
}

// 验证输入区可只带图片发送，并能移除待发图片与回显缩略图。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/stories/domain/models/chat_image_attachment.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_image_repository.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_composer.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_image_strip.dart';

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final class _FakeImages implements ChatImageRepository {
  @override
  Future<ChatImageAttachment> prepare(Uint8List source) async =>
      throw UnimplementedError();
  @override
  Future<Uint8List> read(ChatImageAttachment image) async => _pixel;
  @override
  Future<List<ChatMessage>> fitRequest(
    List<ChatMessage> messages, {
    required bool Function(List<ChatMessage>) fits,
  }) async => messages;
}

final _image = ChatImageAttachment(
  url: 'chat-media/${'a' * 64}.jpg',
  width: 1024,
  height: 768,
  byteLength: 3,
);

Widget _app({
  required List<ChatImageAttachment> images,
  required bool Function(String) onSubmit,
  ValueChanged<int>? onRemove,
}) => MaterialApp(
  theme: buildNyxTheme(NyxTheme.paperInk),
  home: Scaffold(
    body: BackgroundImageSelectionScope(
      selection: null,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ChatImageDraftScope(
          images: images,
          onRemove: onRemove,
          repository: _FakeImages(),
          child: ChatComposer(
            controller: TextEditingController(),
            onOpenActions: () {},
            onSubmit: onSubmit,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('图片可单独发送，移除后发送键恢复禁用', (tester) async {
    final sent = <String>[];
    var removed = -1;
    await tester.pumpWidget(_app(
      images: [_image],
      onSubmit: (text) {
        sent.add(text);
        return true;
      },
      onRemove: (index) => removed = index,
    ));
    await tester.pump();
    expect(find.bySemanticsLabel('待发送图片 1'), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    expect(sent, ['']);

    await tester.tap(find.byTooltip('移除待发送图片 1'));
    expect(removed, 0);

    await tester.pumpWidget(_app(images: const [], onSubmit: (_) => true));
    await tester.pump();
    final send = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
    );
    expect(send.onPressed, isNull);
    expect(find.bySemanticsLabel('待发送图片 1'), findsNothing);
  });
}

// 验证独立消息投影的 render depth、完整文档筛选和数量边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';

void main() {
  test('repeated variable snapshots count toward the actual frame budget', () {
    const card = '<html><body>card</body></html>';
    final projection = CompatibilityProjection(
      messages: [
        CompatibilityMessage(
          id: 'source',
          text: List.filled(16, '```html\n$card\n```').join('\n'),
          variables: {
            'chat': {'large': 'v' * 65500},
          },
        ),
      ],
    );
    expect(() => projection.frames, throwsA(isA<CompatibilityException>()));
  });

  test(
    'multiple blocks keep canonical index, selection and stable frame leases',
    () {
      const first = '<html><body>first</body></html>';
      const second = '<html><body>second</body></html>';
      CompatibilityProjection project(String body) => CompatibilityProjection(
        renderDepth: 1,
        messages: [
          CompatibilityMessage(
            id: 'source',
            text: first,
            documents: [first, body],
            messageIndex: 12,
            selection: 3,
            variables: const {
              'message': {'flag': true},
            },
          ),
        ],
      );
      final frames = project(second).frames;
      expect(frames, hasLength(2));
      expect(frames.first.messageId, 'source');
      expect(
        frames.map((frame) => frame.sourceMessageId),
        everyElement('source'),
      );
      expect(frames.last.toPlatform().containsKey('sourceMessageId'), isFalse);
      expect(frames.map((frame) => frame.messageId).toSet(), hasLength(2));
      expect(frames.map((frame) => frame.messageIndex), everyElement(12));
      expect(frames.map((frame) => frame.selection), everyElement(3));
      expect(frames.map((frame) => frame.variablesJson).toSet(), hasLength(1));
      final updated = project('<html><body>updated</body></html>').frames;
      expect(updated.last.messageId, frames.last.messageId);
      expect(updated.first.sameAs(frames.first), isTrue);
      expect(updated.last.sameAs(frames.last), isFalse);
      expect(project(second).frames.last.toPlatform()['messageIndex'], 12);
    },
  );

  test('depth counts messages, frame cap counts all selected blocks', () {
    const card = '<html><body>card</body></html>';
    final messages = [
      CompatibilityMessage(id: 'source', text: card, documents: [card, card]),
      CompatibilityMessage(id: 'plain', text: 'text'),
    ];
    expect(
      CompatibilityProjection(renderDepth: 1, messages: messages).frames,
      isEmpty,
    );
    expect(
      CompatibilityProjection(renderDepth: 2, messages: messages).frames,
      hasLength(2),
    );
    final crowded = CompatibilityProjection(
      renderDepth: 2,
      messages: [
        CompatibilityMessage(
          id: 'a',
          text: card,
          documents: List.filled(9, card),
        ),
        CompatibilityMessage(
          id: 'b',
          text: card,
          documents: List.filled(8, card),
        ),
      ],
    );
    expect(() => crowded.frames, throwsA(isA<CompatibilityException>()));
    expect(
      () => CompatibilityMessage(
        id: 'invalid',
        text: card,
        documents: ['<script>not a document</script>'],
      ),
      throwsA(isA<CompatibilityException>()),
    );
  });

  test('explicit blocks reject multiple roots and keep a single CRLF root', () {
    const card = '<html>\r\n<body>card</body>\r\n</html>';
    expect(
      () => CompatibilityMessage(
        id: 'source',
        text: card,
        documents: ['$card\n$card'],
      ),
      throwsA(_invalidInput),
    );
    final blocks = [card];
    final message = CompatibilityMessage(
      id: 'source',
      text: '',
      documents: blocks,
    );
    blocks.clear();
    expect(
      CompatibilityProjection(messages: [message]).frames.single.document,
      card,
    );
  });

  test('derived frame ids cannot alias another active source lease', () {
    const card = '<html><body>card</body></html>';
    final first = CompatibilityMessage(
      id: 'source',
      text: card,
      documents: [card, card],
    );
    final id = CompatibilityProjection(messages: [first]).frames.last.messageId;
    final second = CompatibilityMessage(id: id, text: card);
    final projection = CompatibilityProjection(messages: [first, second]);
    expect(() => projection.frames, throwsA(_invalidInput));
    expect(
      CompatibilityProjection(
        messages: [first, second],
        renderDepth: 1,
      ).frames.single.sourceMessageId,
      id,
    );
  });

  test('explicit documents are bounded before projection construction', () {
    const shell = '<html><body></body></html>';
    final body = 'x' * (256 * 1024 - shell.length);
    final card = '<html><body>$body</body></html>';
    final bounded = CompatibilityMessage(
      id: 'source',
      text: card,
      documents: List.filled(4, card),
    );
    expect(bounded.documents, hasLength(4));
    expect(
      () => CompatibilityMessage(
        id: 'source',
        text: card,
        documents: [...bounded.documents!, shell],
      ),
      throwsA(_inputTooLarge),
    );
  });

  test(
    'an explicit empty block list does not bypass retained input budgets',
    () {
      final text = '界' * (256 * 1024 ~/ 3);
      final value = 'v' * (64 * 1024 - 30);
      expect(
        () => CompatibilityProjection(
          messages: [
            for (var i = 0; i < 5; i++)
              CompatibilityMessage(id: 'm$i', text: text, documents: []),
          ],
        ),
        throwsA(_inputTooLarge),
      );
      expect(
        () => CompatibilityProjection(
          messages: [
            for (var i = 0; i < 17; i++)
              CompatibilityMessage(
                id: 'm$i',
                text: '',
                documents: [],
                variables: {
                  'chat': {'large': value},
                },
              ),
          ],
        ),
        throwsA(_inputTooLarge),
      );
      expect(
        CompatibilityProjection(
          messages: [
            CompatibilityMessage(
              id: 'source',
              text: '<html><body>card</body></html>',
              documents: [],
            ),
          ],
        ).frames,
        isEmpty,
      );
    },
  );

  test(
    'render depth selects the latest messages and only complete documents',
    () {
      final projection = CompatibilityProjection(
        renderDepth: 2,
        messages: [
          CompatibilityMessage(
            id: 'old',
            text: '<html><head></head><body>a</body></html>',
          ),
          CompatibilityMessage(id: 'plain', text: 'plain'),
          CompatibilityMessage(
            id: 'recent',
            text: '<html><head></head><body>b</body></html>',
          ),
        ],
      );
      expect(projection.frames.map((frame) => frame.messageId), ['recent']);
      expect(
        CompatibilityProjection(
          renderDepth: 0,
          messages: projection.messages,
        ).frames,
        isEmpty,
      );
      expect(projection.frames.single.toString(), isNot(contains('<html>')));
    },
  );

  test(
    'rejects duplicate identities, invalid depth and excessive messages',
    () {
      final message = CompatibilityMessage(id: 'same', text: 'x');
      expect(
        () => CompatibilityProjection(renderDepth: 17, messages: [message]),
        throwsA(isA<CompatibilityException>()),
      );
      expect(
        () => CompatibilityProjection(
          messages: [
            message,
            CompatibilityMessage(id: 'same', text: 'y'),
          ],
        ),
        throwsA(isA<CompatibilityException>()),
      );
      expect(
        () => CompatibilityProjection(
          messages: [
            for (var index = 0; index < 129; index++)
              CompatibilityMessage(id: 'm$index', text: ''),
          ],
        ),
        throwsA(isA<CompatibilityException>()),
      );
    },
  );
}

final _invalidInput = isA<CompatibilityException>().having(
  (error) => error.issue,
  'issue',
  CompatibilityIssue.invalidInput,
);

final _inputTooLarge = isA<CompatibilityException>().having(
  (error) => error.issue,
  'issue',
  CompatibilityIssue.inputTooLarge,
);

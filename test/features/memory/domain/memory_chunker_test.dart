// 验证分块边界、重叠、稳定身份、内容哈希以及空来源过滤。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_chunk.dart';
import 'package:nyx/features/memory/domain/services/memory_chunker.dart';

MemorySource source(String text, {String speaker = '角色'}) => MemorySource(
  id: 'message-1',
  kind: MemorySourceKind.message,
  text: text,
  speaker: speaker,
);

void main() {
  test('按句末边界切分且保留配置的重叠', () {
    final chunks = const MemoryChunker(
      maxChars: 8,
      overlapChars: 2,
    ).chunk([source('一二三四。五六七八九十。末尾')]);
    expect(chunks.first.text, '一二三四。');
    expect(chunks[1].text, startsWith('四。'));
    expect(chunks.every((chunk) => chunk.text.length <= 8), isTrue);
    expect(chunks.last.text, endsWith('末尾'));
  });

  test('无句末时硬切，零重叠可完整重建原文', () {
    const text = 'abcdefghijklmnopqrstuvwxyz';
    final chunks = const MemoryChunker(
      maxChars: 8,
      overlapChars: 0,
    ).chunk([source(text)]);
    expect(chunks.map((chunk) => chunk.text).join(), text);
    expect(chunks.map((chunk) => chunk.text.length), [8, 8, 8, 2]);
  });

  test('相同原文保持 ID 和哈希，正文或说话人变化只改变哈希', () {
    const chunker = MemoryChunker();
    final first = chunker.chunk([source('旧原文')]).single;
    final same = chunker.chunk([source('旧原文')]).single;
    final edited = chunker.chunk([source('新原文')]).single;
    final speaker = chunker.chunk([source('旧原文', speaker: '用户')]).single;
    expect(first.id, same.id);
    expect(first.hash, same.hash);
    expect(first.id, edited.id);
    expect(first.hash, isNot(edited.hash));
    expect(first.hash, isNot(speaker.hash));
  });

  test('忽略空来源，摘要与同 ID 消息分属不同片段身份', () {
    const chunker = MemoryChunker();
    expect(chunker.chunk([source('  \n ')]), isEmpty);
    final chunks = chunker.chunk([
      source('消息'),
      const MemorySource(
        id: 'message-1',
        kind: MemorySourceKind.summary,
        text: '摘要',
      ),
    ]);
    expect(chunks.map((chunk) => chunk.id).toSet(), hasLength(2));
  });

  test('硬切不会把补充平面字符拆成孤立代理项', () {
    const text = 'abc😀def😀ghi';
    final chunks = const MemoryChunker(
      maxChars: 4,
      overlapChars: 0,
    ).chunk([source(text)]);
    expect(chunks.map((chunk) => chunk.text).join(), text);
    expect(chunks.any((chunk) => chunk.text.runes.contains(0xfffd)), isFalse);
  });
}

// 生成测试专用的角色卡 JSON 与带元数据 PNG，避免依赖真实角色资产。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

Map<String, Object?> cardFields({String name = '测试角色'}) => {
  'name': name,
  'description': '测试简介',
  'first_mes': '你好，我是{{char}}。',
  'tags': ['森林', '冒险'],
  'character_book': {
    'entries': [
      {
        'keys': ['森林'],
        'content': '一片测试树林。',
      },
    ],
  },
  'extensions': {'unknown_field': '保留原文'},
};

Uint8List jsonBytes(Object json) =>
    Uint8List.fromList(utf8.encode(jsonEncode(json)));

Uint8List cardDocument({int version = 3, String name = '测试角色'}) => jsonBytes({
  'spec': 'chara_card_v$version',
  'spec_version': '$version.0',
  'data': cardFields(name: name),
});

List<int> cardText(Uint8List document, {String keyword = 'chara'}) => [
  ...ascii.encode(keyword),
  0,
  ...ascii.encode(base64Encode(document)),
];

/// A generated 2-by-3 RGB image, optionally carrying card metadata.
Uint8List testPng({
  List<(String, List<int>)> chunks = const [],
  int width = 2,
}) {
  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, 3)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  final pixels = <int>[
    for (var i = 0; i < 3; i++) ...[0, 169, 119, 56, 31, 112, 98],
  ];
  return Uint8List.fromList([
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
    ..._chunk('IHDR', header.buffer.asUint8List()),
    for (final (type, content) in chunks) ..._chunk(type, content),
    ..._chunk('IDAT', zlib.encode(pixels)),
    ..._chunk('IEND', const []),
  ]);
}

Uint8List cardPng() => testPng(chunks: [('tEXt', cardText(cardDocument()))]);

List<int> _chunk(String type, List<int> content) {
  final data = [...ascii.encode(type), ...content];
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc >>> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
    }
  }
  return [..._uint32(content.length), ...data, ..._uint32(crc ^ 0xffffffff)];
}

Uint8List _uint32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

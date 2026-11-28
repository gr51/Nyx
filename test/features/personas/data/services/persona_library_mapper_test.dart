// 验证人设库文档的往返、严格字段、版本边界与数量长度限制。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/personas/data/services/persona_library_mapper.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/models/persona_limits.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

final _library = PersonaLibrary(
  revision: 4,
  defaultPersonaId: 'traveler',
  personas: const [
    Persona(id: 'traveler', name: '旅人', description: '背着旧相机。'),
    Persona(
      id: 'scholar',
      name: '学者',
      description: '习惯追问。',
      placement: PersonaPlacement.atDepth,
      depth: 4,
      role: PromptRole.user,
    ),
    Persona(id: 'silent', name: '无名', placement: PersonaPlacement.none),
  ],
);

Map<String, dynamic> _document() =>
    jsonDecode(utf8.decode(PersonaLibraryMapper.encode(_library)))
        as Map<String, dynamic>;

PersonaIssue? _decodeIssue(Object? document) {
  try {
    PersonaLibraryMapper.decode(utf8.encode(jsonEncode(document)));
    return null;
  } on PersonaException catch (error) {
    return error.issue;
  }
}

PersonaIssue? _encodeIssue(PersonaLibrary library) {
  try {
    PersonaLibraryMapper.encode(library);
    return null;
  } on PersonaException catch (error) {
    return error.issue;
  }
}

void main() {
  test('duplicate and escaped duplicate fields are rejected without source text', () {
    for (final source in [
      '{"version":2,${utf8.decode(PersonaLibraryMapper.encode(_library)).substring(1)}',
      utf8.decode(PersonaLibraryMapper.encode(_library)).replaceFirst(
        '"name":"旅人"', r'"name":"private-name","na\u006de":"旅人"',
      ),
      '{"version":1,"nested":${'[' * 20}0${']' * 20}}',
    ]) {
      expect(() => PersonaLibraryMapper.decode(utf8.encode(source)),
        throwsA(isA<PersonaException>()
          .having((error) => error.issue, 'issue', PersonaIssue.corrupt)
          .having((error) => error.toString(), 'redacted', isNot(contains('private-name')))));
    }
  });

  test('round trips every field', () {
    final result = PersonaLibraryMapper.decode(
      PersonaLibraryMapper.encode(_library),
    );

    expect(result.personas, _library.personas);
    expect(result.defaultPersonaId, 'traveler');
    expect(result.revision, 4);
    expect(_document()['version'], PersonaLibraryMapper.version);
  });

  test('round trips an empty library', () {
    final result = PersonaLibraryMapper.decode(
      PersonaLibraryMapper.encode(PersonaLibrary()),
    );

    expect(result.personas, isEmpty);
    expect(result.defaultPersonaId, isNull);
    expect(result.revision, 0);
  });

  test('a document from a newer version is reported as unsupported', () {
    expect(
      _decodeIssue(_document()..['version'] = PersonaLibraryMapper.version + 1),
      PersonaIssue.unsupported,
    );
  });

  final corrupt = <String, void Function(Map<String, dynamic>)>{
    'missing version': (d) => d.remove('version'),
    'zero version': (d) => d['version'] = 0,
    'noninteger version': (d) => d['version'] = '1',
    'unknown root field': (d) => d['apiKey'] = 'synthetic',
    'missing default': (d) => d.remove('defaultPersonaId'),
    'default without a persona': (d) => d['defaultPersonaId'] = 'deleted',
    'nonstring default': (d) => d['defaultPersonaId'] = 1,
    'negative revision': (d) => d['revision'] = -1,
    'noninteger revision': (d) => d['revision'] = 1.5,
    'personas not a list': (d) => d['personas'] = {},
    'persona not an object': (d) => d['personas'][0] = 'traveler',
    'unknown persona field': (d) => d['personas'][0]['avatar'] = 'x',
    'missing persona field': (d) => (d['personas'][0] as Map).remove('role'),
    'unknown placement': (d) => d['personas'][0]['placement'] = 'top',
    'unknown role': (d) => d['personas'][0]['role'] = 'tool',
    'noninteger depth': (d) => d['personas'][0]['depth'] = '2',
    'negative depth': (d) => d['personas'][0]['depth'] = -1,
    'blank name': (d) => d['personas'][0]['name'] = ' ',
    'bad id': (d) => d['personas'][0]['id'] = 'has space',
    'duplicate id': (d) => d['personas'][1]['id'] = 'traveler',
    'oversized name': (d) =>
        d['personas'][0]['name'] = '旅' * (PersonaLimits.name + 1),
  };
  for (final MapEntry(key: name, value: damage) in corrupt.entries) {
    test('rejects $name as corrupt', () {
      final document = _document();
      damage(document);
      expect(_decodeIssue(document), PersonaIssue.corrupt);
    });
  }

  test('rejects text that is not a JSON object as corrupt', () {
    expect(_decodeIssue([]), PersonaIssue.corrupt);
    expect(
      () => PersonaLibraryMapper.decode([0xff, 0xfe]),
      throwsA(
        isA<PersonaException>().having(
          (error) => error.issue,
          'issue',
          PersonaIssue.corrupt,
        ),
      ),
    );
  });

  test('refuses to encode a library over its limits', () {
    Persona numbered(int index) => Persona(id: 'p$index', name: '人设 $index');

    expect(
      _encodeIssue(
        PersonaLibrary(
          personas: [
            for (var index = 0; index < PersonaLimits.personas; index++)
              numbered(index),
          ],
        ),
      ),
      isNull,
    );
    expect(
      _encodeIssue(
        PersonaLibrary(
          personas: [
            for (var index = 0; index <= PersonaLimits.personas; index++)
              numbered(index),
          ],
        ),
      ),
      PersonaIssue.tooLarge,
    );
    expect(
      _encodeIssue(
        PersonaLibrary(
          personas: [
            Persona(
              id: 'p',
              name: '旅人',
              description: 'a' * (PersonaLimits.description + 1),
            ),
          ],
        ),
      ),
      PersonaIssue.tooLarge,
    );
  });

  test('refuses to encode an invalid library', () {
    expect(
      _encodeIssue(
        PersonaLibrary(
          personas: const [Persona(id: 'p', name: ' ')],
        ),
      ),
      PersonaIssue.invalid,
    );
    expect(
      _encodeIssue(
        PersonaLibrary(
          personas: const [
            Persona(id: 'p', name: '旅人'),
            Persona(id: 'p', name: '学者'),
          ],
        ),
      ),
      PersonaIssue.invalid,
    );
    expect(
      _encodeIssue(PersonaLibrary(defaultPersonaId: 'deleted')),
      PersonaIssue.invalid,
    );
  });
}

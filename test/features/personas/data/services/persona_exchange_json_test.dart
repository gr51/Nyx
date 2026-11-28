// 验证人设导入副本身份、原默认保留与交换文件不含本地绑定。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/personas/data/services/persona_exchange_json.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_exchange_repository.dart';
import 'package:nyx/features/personas/presentation/view_models/personas_view_model.dart';
import '../../../../support/memory_persona_repository.dart';

void main() {
  test('native and foreign imports reject duplicate fields', () {
    for (final source in [
      '{"spec":"nyx_personas","version":2,"version":1,"personas":[]}',
      r'{"personas":{"x":"private-name","\u0078":"人设"},"persona_descriptions":{}}',
    ]) {
      expect(() => PersonaExchangeJson.decode(utf8.encode(source)),
        throwsA(isA<PersonaExchangeException>()
          .having((error) => error.toString(), 'redacted', isNot(contains('private-name')))));
    }
  });

  test('native exchange omits defaults and import appends a new identity', () async {
    const original = Persona(id: 'same', name: '原人设', description: '描述');
    final bytes = PersonaExchangeJson.encode([original]);
    final raw = jsonDecode(utf8.decode(bytes)) as Map;
    expect(raw.keys, unorderedEquals(['spec', 'version', 'personas']));
    final repository = MemoryPersonaRepository(PersonaLibrary(personas: [original], defaultPersonaId: original.id));
    final model = PersonasViewModel(repository, exchange: _Exchange(PersonaExchangeJson.decode(bytes)));
    addTearDown(model.dispose);
    await model.load();
    await model.pickImport();
    expect(repository.library.personas, [original]);
    expect(await model.confirmImport(), isTrue);
    expect(repository.library.personas, hasLength(2));
    expect(repository.library.defaultPersonaId, original.id);
    expect(repository.library.personas.last.id, isNot(original.id));
  });
  test('unsupported Tavern placement rejects the complete import', () {
    final bytes = utf8.encode(jsonEncode({'personas': {'x': '人设'}, 'persona_descriptions': {'x': {'position': 2}}}));
    expect(() => PersonaExchangeJson.decode(bytes), throwsA(isA<PersonaExchangeException>()));
  });
}
class _Exchange implements PersonaExchangeRepository {
  _Exchange(this.preview);
  final PersonaImportPreview preview;
  @override
  Future<PersonaImportPreview?> pick() async => preview;
  @override
  Future<void> export(List<Persona> personas) async {}
}

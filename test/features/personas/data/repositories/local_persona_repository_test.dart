// 用真实临时目录验证人设库冷读、修订冲突与损坏文件原样保留。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/personas/data/repositories/local_persona_repository.dart';
import 'package:nyx/features/personas/data/services/persona_library_mapper.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

const _traveler = Persona(id: 'traveler', name: '旅人', description: '背着旧相机。');
const _scholar = Persona(id: 'scholar', name: '学者');

Future<PersonaIssue?> _outcome(Future<PersonaLibrary> operation) async {
  try {
    await operation;
    return null;
  } on PersonaException catch (error) {
    return error.issue;
  }
}

void main() {
  late Directory directory;
  LocalPersonaRepository open() => LocalPersonaRepository(
    file: AtomicDocumentFile(
      fileName: 'nyx-personas.json',
      maxBytes: PersonaLibraryMapper.maxBytes,
      documentsDirectory: () async => directory,
    ),
  );
  File stored() => File('${directory.path}/nyx-personas.json');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-personas-');
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('nothing saved yet reads as an empty library', () async {
    final library = await open().load();

    expect(library.personas, isEmpty);
    expect(library.revision, 0);
    expect(stored().existsSync(), isFalse);
  });

  test('a saved library is read back by a new repository', () async {
    final saved = await open().save(
      PersonaLibrary(
        personas: const [_traveler, _scholar],
        defaultPersonaId: 'traveler',
      ),
    );
    expect(saved.revision, 1);

    final cold = await open().load();
    expect(cold.personas, [_traveler, _scholar]);
    expect(cold.defaultPersona, _traveler);
    expect(cold.revision, 1);
    expect((await open().save(cold.without('scholar'))).revision, 2);
    expect((await open().load()).personas, [_traveler]);
  });

  test('a save from an outdated library is refused', () async {
    final repository = open();
    final first = await repository.save(
      PersonaLibrary(personas: const [_traveler]),
    );
    await repository.save(first.withPersona(_scholar));

    expect(
      await _outcome(repository.save(first.without('traveler'))),
      PersonaIssue.conflict,
    );
    expect((await repository.load()).personas, [_traveler, _scholar]);
  });

  test('deletion and default fallback remain consistent after reopening', () async {
    final repository = open();
    final initial = await repository.save(PersonaLibrary(
      personas: const [_traveler, _scholar], defaultPersonaId: 'traveler',
    ));
    await repository.save(initial.without('scholar'));
    final afterDelete = await open().load();
    expect(afterDelete.resolve('scholar'), _traveler);
    expect(afterDelete.resolve('traveler'), _traveler);
    expect(initial.resolve('scholar'), _scholar);
    await repository.save(afterDelete.without('traveler'));
    final empty = await open().load();
    expect(empty.personas, isEmpty);
    expect(empty.defaultPersonaId, isNull);
    expect(empty.resolve('scholar'), isNull);
    expect(empty.resolve('traveler'), isNull);
    expect(empty.revision, 3);
    expect(await _outcome(repository.save(initial)), PersonaIssue.conflict);
    expect((await open().load()).personas, isEmpty);
  });

  test('of two saves from the same revision only one is kept', () async {
    final repository = open();
    final base = await repository.load();

    final outcomes = await Future.wait([
      _outcome(repository.save(base.withPersona(_traveler))),
      _outcome(open().save(base.withPersona(_scholar))),
    ]);

    expect(outcomes.where((issue) => issue == null), hasLength(1));
    expect(outcomes.where((issue) => issue == PersonaIssue.conflict), [
      PersonaIssue.conflict,
    ]);
    final kept = await repository.load();
    expect(kept.personas, hasLength(1));
    expect(kept.revision, 1);
  });

  test('a corrupt file is reported and left exactly as it is', () async {
    await stored().writeAsString('{"version":1,');
    final before = await stored().readAsBytes();
    final repository = open();

    expect(await _outcome(repository.load()), PersonaIssue.corrupt);
    expect(
      await _outcome(
        repository.save(PersonaLibrary(personas: const [_traveler])),
      ),
      PersonaIssue.corrupt,
    );
    expect(await stored().readAsBytes(), before);
  });

  test('a file from a newer version is never overwritten', () async {
    await stored().writeAsString('{"version":2,"anything":true}');
    final before = await stored().readAsBytes();
    final repository = open();

    expect(await _outcome(repository.load()), PersonaIssue.unsupported);
    expect(
      await _outcome(repository.save(PersonaLibrary())),
      PersonaIssue.unsupported,
    );
    expect(await stored().readAsBytes(), before);
  });

  test('an invalid library is refused before anything is written', () async {
    expect(
      await _outcome(
        open().save(
          PersonaLibrary(
            personas: const [Persona(id: 'p', name: '')],
          ),
        ),
      ),
      PersonaIssue.invalid,
    );
    expect(stored().existsSync(), isFalse);
  });

  test('storage failures surface without paths or platform detail', () async {
    final repository = LocalPersonaRepository(
      file: AtomicDocumentFile(
        fileName: 'nyx-personas.json',
        maxBytes: PersonaLibraryMapper.maxBytes,
        documentsDirectory: () async => Directory('${directory.path}/missing'),
      ),
    );

    expect(await _outcome(repository.load()), PersonaIssue.load);
    expect(
      await _outcome(repository.save(PersonaLibrary())),
      PersonaIssue.save,
    );
  });
}

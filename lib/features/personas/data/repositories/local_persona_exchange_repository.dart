// 通过统一文档选择与另存接口交换人设，不直接修改人设目录。
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import '../../domain/models/persona.dart';
import '../../domain/repositories/persona_exchange_repository.dart';
import '../services/persona_exchange_json.dart';

final class LocalPersonaExchangeRepository implements PersonaExchangeRepository {
  const LocalPersonaExchangeRepository({this.pickFile = pickLocalFile, this.saveFile = saveLocalDocument});
  final PickLocalFile pickFile;
  final SaveLocalDocument saveFile;
  @override
  Future<PersonaImportPreview?> pick() async {
    try {
      final file = await pickFile(extensions: const ['json'], maxBytes: PersonaExchangeJson.maxBytes);
      return file == null ? null : PersonaExchangeJson.decode(file.bytes);
    } on PersonaExchangeException { rethrow; }
      on Exception { throw const PersonaExchangeException('无法读取人设文件，请重试。'); }
  }
  @override
  Future<void> export(List<Persona> personas) async {
    try {
      await saveFile(suggestedName: personas.length == 1 ? 'nyx-persona.json' : 'nyx-personas.json',
        mimeType: 'application/json', bytes: PersonaExchangeJson.encode(personas));
    } on Exception { throw const PersonaExchangeException('无法导出人设，请重试。'); }
  }
}

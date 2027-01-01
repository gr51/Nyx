// 定义人设交换预览与平台文件边界，不包含本地默认或会话绑定。
import '../models/persona.dart';

final class PersonaImportPreview {
  PersonaImportPreview(List<Persona> personas, {this.notice}) : personas = List.unmodifiable(personas);
  final List<Persona> personas;
  final String? notice;
}

abstract interface class PersonaExchangeRepository {
  Future<PersonaImportPreview?> pick();
  Future<void> export(List<Persona> personas);
}

final class PersonaExchangeException implements Exception {
  const PersonaExchangeException(this.message);
  final String message;
}

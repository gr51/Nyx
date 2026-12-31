// 通过平台选图入口与受限栅格规范化导入人设头像，存入私有头像目录。
import 'dart:typed_data';

import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/platform/local_documents.dart';

import '../../domain/repositories/persona_avatar_repository.dart';
import '../services/persona_avatar_store.dart';

final class LocalPersonaAvatarRepository implements PersonaAvatarRepository {
  const LocalPersonaAvatarRepository({
    this.pickDocument = pickLocalDocument,
    this.store = const PersonaAvatarStore(),
  });

  final PickLocalDocument pickDocument;
  final PersonaAvatarStore store;

  @override
  Future<String?> pick() async {
    final Uint8List? bytes;
    try {
      bytes = await pickDocument(
        extensions: ['png', 'jpg', 'jpeg', 'webp'],
        maxBytes: BoundedRasterImage.maxBytes,
      );
    } on LocalDocumentTooLarge {
      throw const PersonaAvatarException(PersonaAvatarIssue.tooLarge);
    } catch (_) {
      throw const PersonaAvatarException(PersonaAvatarIssue.unavailable);
    }
    if (bytes == null) return null;
    try {
      return await store.importImage(bytes);
    } on RasterImageTooLarge {
      throw const PersonaAvatarException(PersonaAvatarIssue.tooLarge);
    } on InvalidRasterImage {
      throw const PersonaAvatarException(PersonaAvatarIssue.invalidImage);
    } catch (_) {
      throw const PersonaAvatarException(PersonaAvatarIssue.storage);
    }
  }

  @override
  Future<Uint8List> load(String avatarId) => store.read(avatarId);
}

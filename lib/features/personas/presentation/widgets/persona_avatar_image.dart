// 经头像仓库按引用读取人设头像并交给图片缓存，并向子树提供读取入口。
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../domain/repositories/persona_avatar_repository.dart';

/// Gives [PersonaAvatar]s below it a way to read stored avatars.
class PersonaAvatarScope extends InheritedWidget {
  const PersonaAvatarScope({
    super.key,
    required this.repository,
    required super.child,
  });

  final PersonaAvatarRepository repository;

  static PersonaAvatarRepository? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PersonaAvatarScope>()
      ?.repository;

  @override
  bool updateShouldNotify(PersonaAvatarScope oldWidget) =>
      !identical(oldWidget.repository, repository);
}

/// A stored persona avatar; equal references share one cache entry.
@immutable
final class PersonaAvatarImage extends ImageProvider<PersonaAvatarImage> {
  const PersonaAvatarImage(this.repository, this.avatarId);

  final PersonaAvatarRepository repository;
  final String avatarId;

  @override
  Future<PersonaAvatarImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    PersonaAvatarImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _codec(decode), scale: 1);

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    final bytes = await repository.load(avatarId);
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is PersonaAvatarImage &&
      identical(other.repository, repository) &&
      other.avatarId == avatarId;

  @override
  int get hashCode => Object.hash(identityHashCode(repository), avatarId);
}

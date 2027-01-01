// 声明从剧情与设定提炼角色外貌与画面提示词的抽象契约，具体文本模型调用由上层提供。
import 'package:nyx/features/model_settings/domain/models/model_target.dart';

import '../models/session_visual_cast.dart';

/// 从剧情中提炼出的候选角色与固定外貌描述。
final class ExtractedVisualCharacter {
  const ExtractedVisualCharacter({
    required this.name,
    this.aliases = const [],
    this.role = VisualCastRole.npc,
    this.appearancePrompt = '',
  });

  final String name;
  final List<String> aliases;
  final VisualCastRole role;
  final String appearancePrompt;
}

/// 一次提炼得到的世界观固定画风 + 候选角色列表。
final class ExtractedCastBundle {
  const ExtractedCastBundle({
    this.stylePrompt = '',
    this.characters = const [],
  });

  final String stylePrompt;
  final List<ExtractedVisualCharacter> characters;
}

/// 从单幕剧情提炼出的生图指令：画面提示词 + 出场角色名列表。
final class ExtractedSceneVisual {
  const ExtractedSceneVisual({
    required this.prompt,
    this.presentNames = const [],
  });

  final String prompt;
  final List<String> presentNames;
}

abstract interface class VisualCastExtractor {
  Future<ExtractedCastBundle> extractCastBundle({
    required String contextText,
    List<String> existingNames = const [],
    String existingStylePrompt = '',
    ModelTarget? sessionTarget,
    bool Function()? isCurrent,
  });

  Future<List<ExtractedVisualCharacter>> extractCharacters({
    required String contextText,
    List<String> existingNames = const [],
    ModelTarget? sessionTarget,
  });

  Future<ExtractedSceneVisual?> extractScenePrompt({
    required String sceneText,
    required List<VisualCastMember> knownCast,
    String stylePrompt = '',
    ModelTarget? sessionTarget,
    bool Function()? isCurrent,
  });
}

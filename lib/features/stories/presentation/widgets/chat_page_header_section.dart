// 组装聊天页顶栏的角色标题、群聊副标题与头像，并转发左右抽屉入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/stories/domain/models/chat_group.dart';

import 'chat_header.dart';

/// 顶栏只读取页面传入的角色与会话摘要，不直接访问会话状态。
class ChatPageHeaderSection extends StatelessWidget {
  const ChatPageHeaderSection({
    super.key,
    required this.character,
    required this.characterName,
    required this.sessionTitle,
    required this.fallbackTitle,
    required this.group,
    required this.groupSpeakerName,
    required this.diagnosticCount,
    this.isGenerating = false,
    this.generatingLabel,
    this.onOpenWorldMap,
    this.worldMapSyncing = false,
    required this.onShowDiagnostics,
    required this.onOpenHistory,
    required this.onOpenSessionContext,
  });

  final CharacterCard? character;
  final String? characterName;
  final String? sessionTitle;
  final String fallbackTitle;
  final ChatGroup? group;
  final String? groupSpeakerName;
  final int diagnosticCount;
  final bool isGenerating;
  final String? generatingLabel;
  final VoidCallback? onOpenWorldMap;
  final bool worldMapSyncing;
  final VoidCallback onShowDiagnostics;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenSessionContext;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final name = (character?.name ?? characterName)?.trim();
    final hasCharacter = name != null && name.isNotEmpty;
    final customTitle = sessionTitle?.trim();
    final effectiveTitle = customTitle != null && customTitle.isNotEmpty
        ? customTitle
        : (hasCharacter ? name : fallbackTitle);
    final portraitPath = character?.portraitPath;
    return ChatHeader(
      diagnosticCount: diagnosticCount,
      isGenerating: isGenerating,
      generatingLabel: generatingLabel ?? s.text('正在回应', 'Responding'),
      onOpenWorldMap: onOpenWorldMap,
      worldMapSyncing: worldMapSyncing,
      onShowDiagnostics: onShowDiagnostics,
      title: effectiveTitle,
      subtitle: group != null
          ? s.text(
              '群聊 · ${group!.members.length} 人 · '
                  '${groupSpeakerName ?? '待选择发言者'}',
              'Group · ${group!.members.length} · '
                  '${groupSpeakerName ?? 'Select speaker'}',
            )
          : hasCharacter
          ? null
          : s.text('未选择角色', 'No character selected'),
      portrait: !hasCharacter
          ? null
          : CharacterPortrait(
              name: effectiveTitle,
              width: 36,
              height: 36,
              radius: 18,
              showZoomIcon: false,
              image: portraitPath == null
                  ? null
                  : localImageProvider(portraitPath),
            ),
      onOpenHistory: onOpenHistory,
      onOpenSessionContext: onOpenSessionContext,
    );
  }
}

// 只读托管离线素材，按角色隔离已稳定表情；流式回复结束前不反复切换立绘。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_expression.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_expression_classifier.dart';
import 'package:nyx/features/library/domain/services/character_expression_marker.dart';

/// 原始回复只用于判定，显示层另行剥离标记；不改写会话、候选或发送给模型的正文。
class ChatExpressionSpriteBuilder extends StatefulWidget {
  const ChatExpressionSpriteBuilder({
    super.key,
    required this.character,
    required this.repository,
    required this.text,
    required this.enabled,
    required this.isStreaming,
    required this.fallback,
    required this.builder,
  });

  final CharacterCard? character;
  final CharacterExpressionSpriteRepository? repository;
  final String text;
  final bool enabled;
  final bool isStreaming;
  final ImageProvider? fallback;
  final Widget Function(BuildContext context, ImageProvider? sprite) builder;

  @override
  State<ChatExpressionSpriteBuilder> createState() =>
      _ChatExpressionSpriteBuilderState();
}

class _ChatExpressionSpriteBuilderState extends State<ChatExpressionSpriteBuilder> {
  final _expressions = <String, String?>{};
  Map<String, Uint8List> _assets = const {};
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _settleExpression();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(ChatExpressionSpriteBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    final characterChanged = oldWidget.character?.id != widget.character?.id;
    if (characterChanged ||
        oldWidget.text != widget.text ||
        oldWidget.isStreaming != widget.isStreaming ||
        oldWidget.enabled != widget.enabled) {
      _settleExpression();
    }
    if (characterChanged ||
        oldWidget.repository != widget.repository ||
        oldWidget.enabled != widget.enabled ||
        !mapEquals(
          oldWidget.character?.expressionSprites,
          widget.character?.expressionSprites,
        )) {
      _assets = const {};
      unawaited(_load());
    }
  }

  void _settleExpression() {
    final character = widget.character;
    if (!widget.enabled || widget.isStreaming || character == null) return;
    _expressions[character.id] = parseCharacterExpressionMarker(widget.text) ??
        classifyCharacterExpression(stripCharacterExpressionMarkers(widget.text));
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final character = widget.character;
    final repository = widget.repository;
    if (!widget.enabled ||
        character == null ||
        character.expressionSprites.isEmpty ||
        repository == null) {
      return;
    }
    try {
      final assets = await repository.loadExpressionSprites(character.id);
      if (!mounted || token != _loadToken) return;
      setState(() => _assets = assets);
    } catch (_) {
      // 素材被删除或不可读取时保留原立绘；不阻断聊天与冷启动。
    }
  }

  @override
  Widget build(BuildContext context) {
    final character = widget.character;
    ImageProvider? sprite = widget.fallback;
    final expression = character == null ? null : _expressions[character.id];
    if (widget.enabled && character != null && expression != null) {
      final map = character.expressionSprites;
      final selected = resolveCharacterExpressionSprite(map, expression);
      final bytes = _assets[selected] ?? _assets[map[characterExpressionFallback]];
      if (bytes != null && bytes.isNotEmpty) {
        final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
        final targetWidth = (MediaQuery.sizeOf(context).width * dpr)
            .round()
            .clamp(360, 1440);
        sprite = ResizeImage.resizeIfNeeded(
          targetWidth,
          null,
          MemoryImage(bytes),
        );
      }
    }
    return widget.builder(context, sprite);
  }
}

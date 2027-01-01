// 利用当前文本模型从剧情或角色设定中自动提炼出场角色外貌与画面提示词，失败时静默降级。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/image_generation/domain/models/image_generation_request.dart';
import 'package:nyx/features/image_generation/domain/models/session_visual_cast.dart';
import 'package:nyx/features/image_generation/domain/services/visual_cast_extractor.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

import '../models/chat_generation_signal.dart';
import '../models/chat_message.dart';
import '../models/chat_routing.dart';
import '../repositories/chat_generation_repository.dart';
import 'chat_generation_service.dart';
import 'chat_route_allocation.dart';
import 'chat_usage_purpose.dart';
import 'chat_worldbook_tokenizer_provider.dart';

final class ChatVisualCastExtractor implements VisualCastExtractor {
  const ChatVisualCastExtractor({
    required this.connections,
    required this.generation,
    required this.tokenizerProvider,
  });

  final ModelConnectionRepository connections;
  final ChatGenerationRepository generation;
  final ChatWorldbookTokenizerProvider tokenizerProvider;

  /// 从角色卡设定、世界书、人设与最近剧情中自动提炼世界观固定画风与所有关键人物固定外貌特征。
  @override
  Future<ExtractedCastBundle> extractCastBundle({
    required String contextText,
    List<String> existingNames = const [],
    String existingStylePrompt = '',
    ModelTarget? sessionTarget,
    bool Function()? isCurrent,
  }) async {
    if (!_isCurrent(isCurrent)) return const ExtractedCastBundle();
    final userBuffer = StringBuffer();
    if (existingStylePrompt.trim().isNotEmpty) {
      userBuffer.writeln('已有固定画风：${existingStylePrompt.trim()}');
    }
    if (existingNames.isNotEmpty) {
      userBuffer.writeln('已有角色：${existingNames.join('、')}');
      userBuffer.writeln();
    }
    userBuffer.writeln('【角色设定、世界观与最近剧情】');
    userBuffer.write(_clip(contextText, 7000));

    final raw = await _runTextModel(
      sessionTarget: sessionTarget,
      systemPrompt: '''你是一个视觉设定与角色档案提炼助手。请根据给定的世界观、世界书、角色设定与剧情，提炼：
1. stylePrompt：适合本故事世界观的统一固定画风词，必须使用英文逗号分隔的 AI 绘图风格标签（如 anime illustration, clean lineart, soft lighting, atmospheric color palette, high detail；不要使用油画、厚涂、impasto、oil painting、painterly 等词），保证角色定妆照与剧情画面画风一致；若已有固定画风可直接沿用或留空。
2. characters：所有有名字的主要人物（包括主角"我"、主角色和重要 NPC）的固定外貌特征。
严格只输出 JSON 对象，不要输出 Markdown 代码块或任何解释。格式：
{"stylePrompt":"English style tags separated by commas","characters":[{"name":"角色名","aliases":["别名"],"role":"protagonist|character|npc","appearance":"外貌特征（发色发型、瞳色、年龄感、脸型气质、常穿服饰与标志配饰，适合直接用于生图提示词）"}]}
若已有角色名在已有列表中，只补充未收录的新角色或完善外貌特征。最多输出 8 个角色。''',
      userPrompt: userBuffer.toString(),
      isCurrent: isCurrent,
    );
    if (!_isCurrent(isCurrent)) return const ExtractedCastBundle();
    if (raw == null || raw.isEmpty) return const ExtractedCastBundle();

    final objText = _extractJsonBlock(raw, array: false);
    if (objText != null) {
      try {
        final decoded = jsonDecode(objText);
        if (decoded is Map) {
          final style = (decoded['stylePrompt'] as String?)?.trim() ?? '';
          final list = decoded['characters'];
          return ExtractedCastBundle(
            stylePrompt: style,
            characters: _parseCharacters(list),
          );
        }
      } catch (_) {
        if (isCurrent != null && _isCurrent(isCurrent)) {
          throw const ImageGenerationFailure(
            ImageGenerationFailureKind.invalidResponse,
            '角色设定提炼结果格式无效',
          );
        }
      }
    }

    final arrText = _extractJsonBlock(raw, array: true);
    if (arrText != null) {
      try {
        return ExtractedCastBundle(
          characters: _parseCharacters(jsonDecode(arrText)),
        );
      } catch (_) {
        if (isCurrent != null && _isCurrent(isCurrent)) {
          throw const ImageGenerationFailure(
            ImageGenerationFailureKind.invalidResponse,
            '角色设定提炼结果格式无效',
          );
        }
      }
    }
    if (isCurrent != null && _isCurrent(isCurrent)) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        '角色设定提炼结果格式无效',
      );
    }
    return const ExtractedCastBundle();
  }

  List<ExtractedVisualCharacter> _parseCharacters(Object? decoded) {
    if (decoded is! List) return const [];
    final result = <ExtractedVisualCharacter>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final name = (item['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) continue;
      result.add(
        ExtractedVisualCharacter(
          name: name,
          aliases: [
            for (final a in (item['aliases'] as List? ?? const []))
              if (a is String && a.trim().isNotEmpty) a.trim(),
          ],
          role: VisualCastRole.fromId(item['role'] as String?),
          appearancePrompt: (item['appearance'] as String?)?.trim() ?? '',
        ),
      );
    }
    return result;
  }

  /// 兼容旧调用：仅返回提炼出的角色列表。
  @override
  Future<List<ExtractedVisualCharacter>> extractCharacters({
    required String contextText,
    List<String> existingNames = const [],
    ModelTarget? sessionTarget,
  }) async => (await extractCastBundle(
    contextText: contextText,
    existingNames: existingNames,
    sessionTarget: sessionTarget,
  )).characters;

  /// 从指定剧情片段提炼适合生图的画面提示词，并识别本幕出场的角色名称。
  @override
  Future<ExtractedSceneVisual?> extractScenePrompt({
    required String sceneText,
    required List<VisualCastMember> knownCast,
    String stylePrompt = '',
    ModelTarget? sessionTarget,
    bool Function()? isCurrent,
  }) async {
    if (!_isCurrent(isCurrent)) return null;
    final userBuffer = StringBuffer();
    if (stylePrompt.trim().isNotEmpty) {
      userBuffer.writeln('固定画风：${stylePrompt.trim()}');
    }
    userBuffer.writeln('【本会话已知角色】');
    if (knownCast.isEmpty) {
      userBuffer.writeln('（当前尚未登记固定角色）');
    } else {
      for (final m in knownCast) {
        final aliasPart = m.aliases.isEmpty
            ? ''
            : '（别名：${m.aliases.join('、')}）';
        final look = m.appearancePrompt.isEmpty ? '无外貌备注' : m.appearancePrompt;
        userBuffer.writeln('- ${m.name}$aliasPart：$look');
      }
    }
    userBuffer.writeln();
    userBuffer.writeln('【本幕剧情】');
    userBuffer.write(_clip(sceneText, 3000));

    final raw = await _runTextModel(
      sessionTarget: sessionTarget,
      systemPrompt: '''你是一个视觉小说分镜与 AI 绘画提示词导演。请根据给定剧情片段和已知角色外貌，提炼出一句高质量、具体、可直接用于生图的画面描述（包含镜头景别、人物动作神态、场景环境、光影氛围），并列出本幕实际入画的角色名。
严格只输出 JSON 对象，不要输出 Markdown 代码块或多余说明：
{"prompt":"画面描述（中英皆可，画面感强、不要出现抽象心理描写）","present":["本幕入画的角色名1","角色名2"]}''',
      userPrompt: userBuffer.toString(),
      isCurrent: isCurrent,
    );
    if (!_isCurrent(isCurrent)) return null;
    if (raw == null || raw.isEmpty) {
      if (isCurrent != null && _isCurrent(isCurrent)) {
        throw const ImageGenerationFailure(
          ImageGenerationFailureKind.invalidResponse,
          '画面提炼结果为空',
        );
      }
      return null;
    }
    final jsonText = _extractJsonBlock(raw, array: false);
    if (jsonText == null) {
      if (isCurrent != null && _isCurrent(isCurrent)) {
        throw const ImageGenerationFailure(
          ImageGenerationFailureKind.invalidResponse,
          '画面提炼结果格式无效',
        );
      }
      return ExtractedSceneVisual(prompt: raw.trim());
    }
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is! Map) {
        throw const FormatException('Expected a scene object');
      }
      final prompt = (decoded['prompt'] as String?)?.trim() ?? '';
      if (prompt.isEmpty) {
        throw const FormatException('Scene prompt is empty');
      }
      final present = [
        for (final item in (decoded['present'] as List? ?? const []))
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ];
      return ExtractedSceneVisual(prompt: prompt, presentNames: present);
    } catch (_) {
      if (isCurrent != null && _isCurrent(isCurrent)) {
        throw const ImageGenerationFailure(
          ImageGenerationFailureKind.invalidResponse,
          '画面提炼结果格式无效',
        );
      }
      return ExtractedSceneVisual(prompt: raw.trim());
    }
  }

  Future<String?> _runTextModel({
    required String systemPrompt,
    required String userPrompt,
    ModelTarget? sessionTarget,
    bool Function()? isCurrent,
  }) async {
    if (!_isCurrent(isCurrent)) return null;
    try {
      final configuration = await connections.loadConfiguration();
      if (!_isCurrent(isCurrent)) return null;
      final target = _resolveTarget(configuration, sessionTarget);
      final allocation = ChatRouteAllocation.prepare(
        configuration: configuration.select(target),
        cursors: const <ChatRoutingCursor>[],
        tokenizerProvider: tokenizerProvider,
      );
      if (allocation == null) {
        if (isCurrent != null && _isCurrent(isCurrent)) {
          throw const ImageGenerationFailure(
            ImageGenerationFailureKind.notConfigured,
            '没有可用的文本模型路由',
          );
        }
        return null;
      }
      final service = ChatGenerationService(generation);
      try {
        if (!_isCurrent(isCurrent)) return null;
        final operation = service.start(
          targetTurnId: 'visual-cast-extract',
          plan: allocation.plan,
          messages: [
            ChatMessage(role: ChatMessageRole.system, content: systemPrompt),
            ChatMessage(role: ChatMessageRole.user, content: userPrompt),
          ],
          sampling: const SamplingParameters(maxTokens: 1024),
          isCurrent: () => _isCurrent(isCurrent),
          onAttempts: (_) {},
        );
        final sub = operation.signals.listen((_) {});
        try {
          final result = await runWithUsagePurpose(
            UsagePurpose.summary,
            () => operation.result,
          ).timeout(const Duration(seconds: 45));
          if (result.kind != ChatGenerationResultKind.completed) {
            debugPrint(
              '[VisualCastExtractor] model failed: kind=${result.kind} failure=${result.failure}',
            );
            if (isCurrent != null && _isCurrent(isCurrent)) {
              throw const ImageGenerationFailure(
                ImageGenerationFailureKind.invalidResponse,
                '文本模型未能完成画面提炼',
              );
            }
            return null;
          }
          return result.text?.trim();
        } finally {
          await sub.cancel();
        }
      } on TimeoutException {
        debugPrint('[VisualCastExtractor] model request timed out (45s)');
        if (isCurrent != null && _isCurrent(isCurrent)) {
          throw const ImageGenerationFailure(
            ImageGenerationFailureKind.network,
            '画面提炼请求超时',
          );
        }
        return null;
      } finally {
        service.dispose();
      }
    } catch (e) {
      debugPrint('[VisualCastExtractor] error: $e');
      if (e is ImageGenerationFailure) rethrow;
      if (isCurrent != null && _isCurrent(isCurrent)) {
        throw const ImageGenerationFailure(
          ImageGenerationFailureKind.unknown,
          '画面提炼请求失败',
        );
      }
      return null;
    }
  }

  static bool _isCurrent(bool Function()? check) {
    if (check == null) return true;
    try {
      return check();
    } catch (_) {
      return false;
    }
  }

  ModelTarget? _resolveTarget(
    ModelConfiguration configuration,
    ModelTarget? sessionTarget,
  ) {
    final dedicated =
        configuration.purposeTargets[ModelUsagePurpose.imagePrompt];
    if (dedicated != null && configuration.contains(dedicated)) {
      return dedicated;
    }
    final summary = configuration.purposeTargets[ModelUsagePurpose.summary];
    if (summary != null && configuration.contains(summary)) return summary;
    return sessionTarget ?? configuration.currentTarget;
  }

  static String _clip(String text, int maxChars) {
    final trimmed = text.trim();
    if (trimmed.length <= maxChars) return trimmed;
    return trimmed.substring(trimmed.length - maxChars);
  }

  static String? _extractJsonBlock(String raw, {required bool array}) {
    final open = array ? '[' : '{';
    final close = array ? ']' : '}';
    final start = raw.indexOf(open);
    final end = raw.lastIndexOf(close);
    if (start < 0 || end <= start) return null;
    return raw.substring(start, end + 1);
  }
}

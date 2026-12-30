// 并行图像生成调度器：独立于主聊天状态机运行，支持多任务排队、自动装配参考图、绑定定妆照与舞台切换。
import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/image_generation_protocol.dart';
import '../models/image_generation_request.dart';
import '../models/session_visual_cast.dart';
import '../repositories/image_generation_repository.dart';
import 'visual_cast_extractor.dart';

enum ImageGenerationTaskStatus { queued, running, completed, failed }

final class ImageGenerationTask {
  ImageGenerationTask({
    required this.id,
    required this.sessionId,
    required this.prompt,
    required this.aspectRatio,
    this.messageKey,
    this.castMemberIds = const [],
    this.castMemberNames = const [],
    this.isPortraitSheet = false,
    this.bindToMemberId,
    this.status = ImageGenerationTaskStatus.queued,
    this.errorMessage,
    this.resultImage,
  });

  final String id;
  final String sessionId;
  final String prompt;
  final ImageAspectRatio aspectRatio;
  final String? messageKey;
  final List<String> castMemberIds;
  final List<String> castMemberNames;
  final bool isPortraitSheet;

  /// 若指定，出图后自动将结果绑定为该角色的主定妆参考图。
  final String? bindToMemberId;

  ImageGenerationTaskStatus status;
  String? errorMessage;
  SessionGeneratedImage? resultImage;
}

/// 全局/会话级并行图像生成控制器，不触碰 ChatViewModel.busy，不阻塞聊天与卡片脚本。
final class ImageGenerationScheduler extends ChangeNotifier {
  ImageGenerationScheduler({
    required this.configRepository,
    required this.visualRepository,
    required this.adapter,
    this.extractor,
    this.maxConcurrent = 2,
  });

  final ImageGenerationConfigRepository configRepository;
  final SessionVisualRepository visualRepository;
  final ImageGenerationAdapter adapter;
  final VisualCastExtractor? extractor;
  final int maxConcurrent;

  final _states = <String, SessionVisualState>{};
  final _loadingSessions = <String, Future<SessionVisualState>>{};
  final _tasks = <ImageGenerationTask>[];
  final _queue = Queue<ImageGenerationTask>();
  final _imageCache = <String, Uint8List>{};
  final _failedImagePaths = <String>{};
  final _inFlightImageLoads = <String, Future<Uint8List?>>{};
  int _activeCount = 0;
  int _sequence = 0;
  bool _disposed = false;

  /// 读取已加载到内存的会话视觉状态；未加载时返回空状态并异步触发加载。
  SessionVisualState stateOf(String sessionId) {
    final cached = _states[sessionId];
    if (cached != null) return cached;
    unawaited(ensureLoaded(sessionId));
    return SessionVisualState(sessionId: sessionId);
  }

  Future<SessionVisualState> ensureLoaded(String sessionId) {
    final existing = _states[sessionId];
    if (existing != null) return Future.value(existing);
    return _loadingSessions[sessionId] ??= visualRepository
        .load(sessionId)
        .then((loaded) {
          _loadingSessions.remove(sessionId);
          _states[sessionId] = loaded;
          _notify();
          return loaded;
        })
        .catchError((_) {
          _loadingSessions.remove(sessionId);
          return SessionVisualState(sessionId: sessionId);
        });
  }

  List<ImageGenerationTask> tasksForSession(String sessionId) => [
    for (final t in _tasks)
      if (t.sessionId == sessionId) t,
  ];

  List<ImageGenerationTask> activeTasksForSession(String sessionId) => [
    for (final t in _tasks)
      if (t.sessionId == sessionId &&
          (t.status == ImageGenerationTaskStatus.queued ||
              t.status == ImageGenerationTaskStatus.running))
        t,
  ];

  List<ImageGenerationTask> tasksForMessage(
    String sessionId,
    String? messageKey,
  ) {
    if (messageKey == null || messageKey.isEmpty) return const [];
    return [
      for (final t in _tasks)
        if (t.sessionId == sessionId &&
            t.messageKey == messageKey &&
            (t.status == ImageGenerationTaskStatus.queued ||
                t.status == ImageGenerationTaskStatus.running ||
                t.status == ImageGenerationTaskStatus.failed))
          t,
    ];
  }

  static const _maxImageCacheEntries = 24;

  bool isImageLoadFailed(String? relativePath) =>
      relativePath != null && _failedImagePaths.contains(relativePath);

  void retryLoadImageBytes(String relativePath) {
    if (relativePath.isEmpty) return;
    _failedImagePaths.remove(relativePath);
    _notify();
    unawaited(loadImageBytes(relativePath));
  }

  Uint8List? cachedImageBytes(String? relativePath) {
    if (relativePath == null || relativePath.isEmpty) return null;
    final hit = _imageCache.remove(relativePath);
    if (hit != null) {
      _imageCache[relativePath] = hit;
      return hit;
    }
    if (!_failedImagePaths.contains(relativePath) &&
        !_inFlightImageLoads.containsKey(relativePath)) {
      unawaited(loadImageBytes(relativePath));
    }
    return null;
  }

  void _putImageCache(String relativePath, Uint8List bytes) {
    _failedImagePaths.remove(relativePath);
    _imageCache.remove(relativePath);
    while (_imageCache.length >= _maxImageCacheEntries) {
      _imageCache.remove(_imageCache.keys.first);
    }
    _imageCache[relativePath] = bytes;
  }

  Future<Uint8List?> loadImageBytes(String relativePath) {
    final hit = _imageCache.remove(relativePath);
    if (hit != null) {
      _imageCache[relativePath] = hit;
      return Future.value(hit);
    }
    final pending = _inFlightImageLoads[relativePath];
    if (pending != null) return pending;
    final future = _readImageBytes(relativePath);
    _inFlightImageLoads[relativePath] = future;
    return future;
  }

  Future<Uint8List?> _readImageBytes(String relativePath) async {
    try {
      final bytes = await visualRepository.readImageBytes(relativePath);
      if (bytes != null) {
        _putImageCache(relativePath, bytes);
        _notify();
      } else if (_failedImagePaths.add(relativePath)) {
        _notify();
      }
      return bytes;
    } catch (_) {
      if (_failedImagePaths.add(relativePath)) {
        _notify();
      }
      return null;
    } finally {
      _inFlightImageLoads.remove(relativePath);
    }
  }

  Future<void> _updateState(
    String sessionId,
    SessionVisualState Function(SessionVisualState current) transform,
  ) async {
    final current = await ensureLoaded(sessionId);
    final next = transform(current);
    _states[sessionId] = next;
    _notify();
    await visualRepository.save(next);
  }

  Future<void> updateSessionStyle({
    required String sessionId,
    String? stylePrompt,
    String? negativePrompt,
    String? defaultAspectRatioId,
  }) => _updateState(
    sessionId,
    (s) => s.copyWith(
      stylePrompt: stylePrompt,
      negativePrompt: negativePrompt,
      defaultAspectRatioId: defaultAspectRatioId,
    ),
  );

  Future<void> setAutoGenerateImages({
    required String sessionId,
    required bool enabled,
  }) => _updateState(
    sessionId,
    (s) => s.copyWith(autoGenerateImages: enabled),
  );

  /// 自动为指定消息总结剧情画面与出场人物；若本会话存在尚未定妆的角色，先后台并行生成并锁定全部角色形象（带画风），再按匹配到的出场角色生成本幕配图。
  Future<void> autoGenerateForMessage({
    required String sessionId,
    required String messageKey,
    required String sceneText,
    required String storyContextText,
  }) async {
    final trimmed = sceneText.trim();
    if (trimmed.isEmpty) return;
    final state = await ensureLoaded(sessionId);
    if (!state.autoGenerateImages) return;
    if (state.imagesForMessage(messageKey).isNotEmpty ||
        tasksForMessage(sessionId, messageKey).isNotEmpty) {
      return;
    }
    final config = await configRepository.load();
    if (config.activeProfile?.isReady != true) return;

    final ext = extractor;
    if (ext == null) return;

    // 首次或画风/角色尚为空时，先从世界观与设定提炼画风与角色
    var latest = state;
    if (latest.members.isEmpty || latest.stylePrompt.trim().isEmpty) {
      await extractAndMergeCast(
        sessionId: sessionId,
        contextText: storyContextText,
      );
      latest = stateOf(sessionId);
    }

    // 后台一次将所有尚未绑定定妆照的角色生成形象并锁定（自动带入会话固定画风）
    final portraitCompleters = <Future<void>>[];
    for (final member in latest.members) {
      if (member.hasReferenceImage) continue;
      final alreadyRunning = _tasks.any(
        (t) =>
            t.sessionId == sessionId &&
            t.bindToMemberId == member.id &&
            (t.status == ImageGenerationTaskStatus.queued ||
                t.status == ImageGenerationTaskStatus.running),
      );
      if (alreadyRunning) continue;
      final desc = member.appearancePrompt.trim().isNotEmpty
          ? '${member.name}，${member.appearancePrompt.trim()}'
          : '角色 ${member.name} 的全身立绘定妆照';
      final task = enqueue(
        sessionId: sessionId,
        prompt: desc,
        aspectRatio: ImageAspectRatio.portrait34,
        castMemberIds: [member.id],
        isPortraitSheet: true,
        bindToMemberId: member.id,
      );
      portraitCompleters.add(_waitForTask(task.id));
    }

    // 同时让 AI 总结本幕剧情画面与出场人物
    final extracted = await ext.extractScenePrompt(
      sceneText: trimmed,
      knownCast: latest.members,
      stylePrompt: latest.stylePrompt,
    );
    if (extracted == null || extracted.prompt.trim().isEmpty) return;
    await saveScenePromptDraft(
      sessionId: sessionId,
      messageKey: messageKey,
      prompt: extracted.prompt,
    );

    // 若有刚提交的角色定妆照，等待其完成以便配图直接带上最新锁定参考图
    if (portraitCompleters.isNotEmpty) {
      await Future.wait(portraitCompleters);
    }

    final refreshed = stateOf(sessionId);
    final matchedIds = <String>[];
    for (final name in extracted.presentNames) {
      for (final m in refreshed.members) {
        if (m.matchesName(name) && !matchedIds.contains(m.id)) {
          matchedIds.add(m.id);
        }
      }
    }
    enqueue(
      sessionId: sessionId,
      prompt: extracted.prompt,
      aspectRatio: ImageAspectRatio.fromId(refreshed.defaultAspectRatioId),
      messageKey: messageKey,
      castMemberIds: matchedIds,
    );
  }

  Future<void> _waitForTask(String taskId) {
    final completer = Completer<void>();
    void check() {
      final task = _tasks.where((t) => t.id == taskId).firstOrNull;
      if (task == null ||
          task.status == ImageGenerationTaskStatus.completed ||
          task.status == ImageGenerationTaskStatus.failed) {
        removeListener(check);
        if (!completer.isCompleted) completer.complete();
      }
    }

    addListener(check);
    check();
    return completer.future.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        removeListener(check);
      },
    );
  }

  /// 持久化某条消息（或默认草稿）的画面提示词，重新打开工作室弹窗时自动恢复。
  Future<void> saveScenePromptDraft({
    required String sessionId,
    String? messageKey,
    required String prompt,
  }) => _updateState(sessionId, (s) {
    final key = (messageKey == null || messageKey.isEmpty)
        ? '__default__'
        : messageKey;
    final next = Map<String, String>.from(s.scenePromptDrafts);
    if (prompt.trim().isEmpty) {
      next.remove(key);
    } else {
      next[key] = prompt.trim();
      if (next.length > 40) {
        next.remove(next.keys.first);
      }
    }
    return s.copyWith(scenePromptDrafts: next);
  });

  /// 新增或更新本会话角色形象（支持从外部文件或字节导入参考图）。
  Future<VisualCastMember> upsertCastMember({
    required String sessionId,
    VisualCastMember? existing,
    required String name,
    List<String> aliases = const [],
    VisualCastRole role = VisualCastRole.npc,
    String appearancePrompt = '',
    List<String>? referenceImagePaths,
    String? sourceTag,
  }) async {
    final id =
        existing?.id ??
        'cast-${DateTime.now().millisecondsSinceEpoch}-${++_sequence}';
    final member = VisualCastMember(
      id: id,
      name: name.trim(),
      aliases: aliases,
      role: role,
      appearancePrompt: appearancePrompt.trim(),
      referenceImagePaths:
          referenceImagePaths ?? existing?.referenceImagePaths ?? const [],
      sourceTag: sourceTag ?? existing?.sourceTag,
    );
    await _updateState(sessionId, (s) {
      final list = [...s.members];
      final idx = list.indexWhere((m) => m.id == id);
      if (idx >= 0) {
        list[idx] = member;
      } else {
        list.add(member);
      }
      return s.copyWith(members: list);
    });
    return member;
  }

  Future<void> removeCastMember(String sessionId, String memberId) =>
      _updateState(
        sessionId,
        (s) => s.copyWith(
          members: [
            for (final m in s.members)
              if (m.id != memberId) m,
          ],
        ),
      );

  /// 把任意图片字节保存并绑定为某个角色的参考图（最多保留 2 张，新的放首位）。
  Future<String> attachReferenceBytes({
    required String sessionId,
    required String memberId,
    required Uint8List bytes,
  }) async {
    final relative = await visualRepository.saveImageBytes(bytes);
    _imageCache[relative] = bytes;
    await bindImagePathToMember(
      sessionId: sessionId,
      memberId: memberId,
      imagePath: relative,
    );
    return relative;
  }

  /// 将已有相对路径（例如刚生成的图）绑定为某角色主定妆参考图。
  Future<void> bindImagePathToMember({
    required String sessionId,
    required String memberId,
    required String imagePath,
  }) => _updateState(sessionId, (s) {
    final list = [
      for (final m in s.members)
        if (m.id == memberId)
          m.copyWith(
            referenceImagePaths: [
              imagePath,
              for (final p in m.referenceImagePaths)
                if (p != imagePath) p,
            ].take(2).toList(growable: false),
          )
        else
          m,
    ];
    return s.copyWith(members: list);
  });

  /// 清除某角色的绑定参考图。
  Future<void> clearMemberReferenceImages({
    required String sessionId,
    required String memberId,
  }) => _updateState(sessionId, (s) {
    final list = [
      for (final m in s.members)
        if (m.id == memberId) m.copyWith(referenceImagePaths: const []) else m,
    ];
    return s.copyWith(members: list);
  });

  /// 从本地文件路径导入（如角色卡头像/人设头像）并设为某角色参考图。
  Future<String?> importReferenceFile({
    required String sessionId,
    required String memberId,
    required String filePath,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    return attachReferenceBytes(
      sessionId: sessionId,
      memberId: memberId,
      bytes: bytes,
    );
  }

  /// 一键将当前角色卡与玩家人设补齐到本会话演员表（若尚未存在）。
  Future<void> seedDefaultCast({
    required String sessionId,
    required String characterName,
    String characterAppearance = '',
    String? characterPortraitPath,
    String? personaName,
    String personaAppearance = '',
    Uint8List? personaAvatarBytes,
  }) async {
    final state = await ensureLoaded(sessionId);
    if (characterName.trim().isNotEmpty &&
        !state.members.any((m) => m.matchesName(characterName))) {
      String? refPath;
      if (characterPortraitPath != null && characterPortraitPath.isNotEmpty) {
        final file = File(characterPortraitPath);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            refPath = await visualRepository.saveImageBytes(bytes);
            _putImageCache(refPath, bytes);
          }
        }
      }
      await upsertCastMember(
        sessionId: sessionId,
        name: characterName,
        role: VisualCastRole.character,
        appearancePrompt: characterAppearance,
        referenceImagePaths: refPath == null ? const [] : [refPath],
        sourceTag: 'card-main',
      );
    }
    if (personaName != null &&
        personaName.trim().isNotEmpty &&
        !stateOf(sessionId).members.any(
          (m) =>
              m.role == VisualCastRole.protagonist ||
              m.matchesName(personaName),
        )) {
      String? refPath;
      if (personaAvatarBytes != null && personaAvatarBytes.isNotEmpty) {
        refPath = await visualRepository.saveImageBytes(personaAvatarBytes);
        _putImageCache(refPath, personaAvatarBytes);
      }
      await upsertCastMember(
        sessionId: sessionId,
        name: personaName,
        aliases: const ['我', '主角'],
        role: VisualCastRole.protagonist,
        appearancePrompt: personaAppearance,
        referenceImagePaths: refPath == null ? const [] : [refPath],
        sourceTag: 'persona',
      );
    }
  }

  /// 调用当前文本模型从世界观、世界书与剧情中提炼固定画风与新角色，自动合入会话视觉状态。
  Future<List<VisualCastMember>> extractAndMergeCast({
    required String sessionId,
    required String contextText,
  }) async {
    final ext = extractor;
    if (ext == null) return const [];
    final current = await ensureLoaded(sessionId);
    final bundle = await ext.extractCastBundle(
      contextText: contextText,
      existingNames: [for (final m in current.members) m.name],
      existingStylePrompt: current.stylePrompt,
    );
    if (current.stylePrompt.trim().isEmpty &&
        bundle.stylePrompt.trim().isNotEmpty) {
      await updateSessionStyle(
        sessionId: sessionId,
        stylePrompt: bundle.stylePrompt.trim(),
      );
    }
    final added = <VisualCastMember>[];
    for (final item in bundle.characters) {
      final latest = stateOf(sessionId);
      final match = latest.members
          .where((m) => m.matchesName(item.name))
          .firstOrNull;
      if (match != null) {
        if (match.appearancePrompt.isEmpty &&
            item.appearancePrompt.isNotEmpty) {
          final updated = await upsertCastMember(
            sessionId: sessionId,
            existing: match,
            name: match.name,
            aliases: {...match.aliases, ...item.aliases}.toList(),
            role: match.role,
            appearancePrompt: item.appearancePrompt,
          );
          added.add(updated);
        }
        continue;
      }
      final created = await upsertCastMember(
        sessionId: sessionId,
        name: item.name,
        aliases: item.aliases,
        role: item.role,
        appearancePrompt: item.appearancePrompt,
        sourceTag: 'extracted',
      );
      added.add(created);
    }
    return added;
  }

  /// 将某张生成图设为当前会话的视觉小说舞台背景或立绘（传 null 清空）。
  Future<void> setStageOverride({
    required String sessionId,
    String? backgroundPath,
    bool clearBackground = false,
    String? spritePath,
    bool clearSprite = false,
  }) async {
    if (backgroundPath != null) await loadImageBytes(backgroundPath);
    if (spritePath != null) await loadImageBytes(spritePath);
    await _updateState(
      sessionId,
      (s) => s.copyWith(
        stageBackgroundPath: backgroundPath,
        clearStageBackground: clearBackground,
        stageSpritePath: spritePath,
        clearStageSprite: clearSprite,
      ),
    );
  }

  Future<void> deleteGeneratedImage(String sessionId, String imageId) =>
      _updateState(sessionId, (s) {
        final target = s.gallery.where((g) => g.id == imageId).firstOrNull;
        return s.copyWith(
          gallery: [
            for (final g in s.gallery)
              if (g.id != imageId) g,
          ],
          clearStageBackground:
              target != null && s.stageBackgroundPath == target.imagePath,
          clearStageSprite:
              target != null && s.stageSpritePath == target.imagePath,
        );
      });

  Future<void> deleteSession(String sessionId) async {
    _states.remove(sessionId);
    _tasks.removeWhere((t) => t.sessionId == sessionId);
    _queue.removeWhere((t) => t.sessionId == sessionId);
    _notify();
    await visualRepository.deleteSession(sessionId);
  }

  void dismissTask(String taskId) {
    _tasks.removeWhere((t) => t.id == taskId);
    _queue.removeWhere((t) => t.id == taskId);
    _notify();
  }

  /// 提交一个异步并行生图任务，立即返回不阻塞聊天界面。
  ImageGenerationTask enqueue({
    required String sessionId,
    required String prompt,
    ImageAspectRatio aspectRatio = ImageAspectRatio.portrait34,
    String? messageKey,
    List<String> castMemberIds = const [],
    bool isPortraitSheet = false,
    String? bindToMemberId,
  }) {
    final state = stateOf(sessionId);
    final names = [
      for (final id in castMemberIds)
        if (state.memberById(id) case final m?) m.name,
    ];
    final task = ImageGenerationTask(
      id: 'img-task-${DateTime.now().millisecondsSinceEpoch}-${++_sequence}',
      sessionId: sessionId,
      prompt: prompt.trim(),
      aspectRatio: aspectRatio,
      messageKey: messageKey,
      castMemberIds: List.unmodifiable(castMemberIds),
      castMemberNames: List.unmodifiable(names),
      isPortraitSheet: isPortraitSheet,
      bindToMemberId: bindToMemberId,
    );
    _tasks.insert(0, task);
    if (_tasks.length > 30) _tasks.removeLast();
    _queue.addLast(task);
    _notify();
    _pump();
    return task;
  }

  void _pump() {
    while (_activeCount < maxConcurrent && _queue.isNotEmpty) {
      final task = _queue.removeFirst();
      if (task.status != ImageGenerationTaskStatus.queued) continue;
      _activeCount++;
      task.status = ImageGenerationTaskStatus.running;
      _notify();
      unawaited(_execute(task));
    }
  }

  Future<void> _execute(ImageGenerationTask task) async {
    try {
      final config = await configRepository.load();
      final profile = config.activeProfile;
      if (profile == null || !profile.isReady) {
        throw const ImageGenerationFailure(
          ImageGenerationFailureKind.notConfigured,
          '尚未配置图像生成接口，请前往「工坊 → 图像生成」完成配置',
        );
      }
      final state = await ensureLoaded(task.sessionId);
      final references = <ImageReferenceInput>[];
      final appearanceLines = <String>[];
      for (final memberId in task.castMemberIds) {
        final member = state.memberById(memberId);
        if (member == null) continue;
        if (member.appearancePrompt.trim().isNotEmpty) {
          appearanceLines.add('${member.name}：${member.appearancePrompt.trim()}');
        }
        if (profile.protocol.supportsReferenceImages &&
            member.referenceImagePaths.isNotEmpty &&
            references.length < profile.protocol.maxReferenceImages) {
          final bytes = await loadImageBytes(member.referenceImagePaths.first);
          if (bytes != null && bytes.isNotEmpty) {
            references.add(
              ImageReferenceInput(
                characterName: member.name,
                bytes: bytes,
                mimeType: _mimeForPath(member.referenceImagePaths.first),
                appearanceHint: member.appearancePrompt,
              ),
            );
          }
        }
      }

      final composedPrompt = _composeFinalPrompt(
        basePrompt: task.prompt,
        stylePrompt: state.stylePrompt.trim().isNotEmpty
            ? state.stylePrompt.trim()
            : profile.defaultStylePrompt.trim(),
        appearanceLines: appearanceLines,
        references: references,
        isPortraitSheet: task.isPortraitSheet,
      );
      final negative = state.negativePrompt.trim().isNotEmpty
          ? state.negativePrompt.trim()
          : profile.defaultNegativePrompt.trim();

      final result = await adapter.generate(
        profile: profile,
        request: ImageGenerationRequest(
          prompt: composedPrompt,
          negativePrompt: negative,
          aspectRatio: task.aspectRatio,
          references: references,
        ),
      );

      final imagePath = await visualRepository.saveImageBytes(result.bytes);
      _putImageCache(imagePath, result.bytes);
      final record = SessionGeneratedImage(
        id: 'img-${DateTime.now().millisecondsSinceEpoch}-${++_sequence}',
        imagePath: imagePath,
        prompt: task.prompt,
        createdAt: DateTime.now().toUtc(),
        messageKey: task.messageKey,
        aspectRatioId: task.aspectRatio.id,
        castMemberIds: task.castMemberIds,
        castMemberNames: task.castMemberNames,
        isPortraitSheet: task.isPortraitSheet,
      );
      await _updateState(
        task.sessionId,
        (s) => s.copyWith(
          gallery: [record, ...s.gallery].take(80).toList(),
          // 剧情图生成完成后默认展示在视觉小说上方主画面；舞台背景保持系统默认色，仅在用户手动设置时变更。
          stageSpritePath: imagePath,
        ),
      );
      if (task.bindToMemberId case final memberId?) {
        await bindImagePathToMember(
          sessionId: task.sessionId,
          memberId: memberId,
          imagePath: imagePath,
        );
      }
      task.resultImage = record;
      task.status = ImageGenerationTaskStatus.completed;
    } on ImageGenerationFailure catch (error) {
      task.status = ImageGenerationTaskStatus.failed;
      task.errorMessage = error.message;
    } catch (error) {
      task.status = ImageGenerationTaskStatus.failed;
      task.errorMessage = '生成失败：$error';
    } finally {
      _activeCount--;
      _notify();
      _pump();
    }
  }

  static String _composeFinalPrompt({
    required String basePrompt,
    required String stylePrompt,
    required List<String> appearanceLines,
    required List<ImageReferenceInput> references,
    required bool isPortraitSheet,
  }) {
    final buffer = StringBuffer();
    if (references.isNotEmpty) {
      buffer.writeln('请严格保持以下参考图对应角色的五官、发色发型、穿搭与形象一致性：');
      for (var i = 0; i < references.length; i++) {
        buffer.writeln('参考图${i + 1} = ${references[i].characterName}');
      }
    }
    if (appearanceLines.isNotEmpty) {
      buffer.writeln('角色固定外貌：${appearanceLines.join('；')}');
    }
    if (isPortraitSheet) {
      buffer.writeln(
        '画面要求：完整全身立绘定妆照（从头到脚完整入画，不要裁切头部或脚部），正面自然站姿，纯白色背景（#FFFFFF，无任何场景元素、杂物或渐变），光线均匀清晰，便于作为角色固定形象参考图。',
      );
    }
    buffer.writeln(basePrompt);
    if (stylePrompt.isNotEmpty) {
      buffer.write('Art style: $stylePrompt');
    }
    return buffer.toString().trim();
  }

  static String _mimeForPath(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _queue.clear();
    super.dispose();
  }
}

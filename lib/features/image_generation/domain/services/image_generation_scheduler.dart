// 并行图像生成调度器：独立于主聊天状态机运行，支持多任务排队、自动装配参考图、绑定定妆照与舞台切换。
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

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
    this.assetKind = VisualAssetKind.finalImage,
    this.seed,
    this.autoAdopt = false,
    this.bindToMemberId,
    this.isCurrent,
    this.status = ImageGenerationTaskStatus.queued,
    this.errorMessage,
    this.resultImage,
    this.resultCandidate,
  });

  final String id;
  final String sessionId;
  final String prompt;
  final ImageAspectRatio aspectRatio;
  final String? messageKey;
  final List<String> castMemberIds;
  final List<String> castMemberNames;
  final bool isPortraitSheet;
  final VisualAssetKind assetKind;
  final int? seed;
  final bool autoAdopt;

  /// 若指定，出图后自动将结果绑定为该角色的主定妆参考图。
  final String? bindToMemberId;
  final bool Function()? isCurrent;

  ImageGenerationTaskStatus status;
  String? errorMessage;
  SessionGeneratedImage? resultImage;
  ImageGenerationCandidate? resultCandidate;
  ImageGenerationFailure? failure;
  bool cancelled = false;
  final Completer<void> _completion = Completer<void>();

  bool get _active =>
      status == ImageGenerationTaskStatus.queued ||
      status == ImageGenerationTaskStatus.running;
}

/// 全局/会话级并行图像生成控制器，不触碰 ChatViewModel.busy，不阻塞聊天与卡片脚本。
final class ImageGenerationScheduler extends ChangeNotifier
    implements BackupWriterLifecycleOwner {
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
  Future<void> _stateMutationTail = Future<void>.value();
  final _pendingImagePaths = <String, int>{};
  final _tasks = <ImageGenerationTask>[];
  final _queue = Queue<ImageGenerationTask>();
  final _imageCache = <String, Uint8List>{};
  final _failedImagePaths = <String>{};
  final _inFlightImageLoads = <String, Future<Uint8List?>>{};
  final _deferredImageCleanup = <String>{};
  final _autoGenerations = <(String, String), Future<bool>>{};
  int _activeCount = 0;
  int _sequence = 0;
  final _seedRandom = Random();
  bool _disposed = false;
  bool _writesFrozen = false;
  bool _retiredAfterRestore = false;

  bool get _writesBlocked => _disposed || _writesFrozen || _retiredAfterRestore;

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
      if (_deferredImageCleanup.remove(relativePath)) {
        unawaited(
          _withStateMutation(() => _deleteImageIfUnreferenced(relativePath)),
        );
      }
    }
  }

  Future<void> _updateState(
    String sessionId,
    SessionVisualState Function(SessionVisualState current) transform, {
    bool Function()? isCurrent,
  }) => _withStateMutation(
    () => _updateStateWhileLocked(sessionId, transform, isCurrent: isCurrent),
  );

  Future<void> _updateStateWhileLocked(
    String sessionId,
    SessionVisualState Function(SessionVisualState current) transform, {
    bool Function()? isCurrent,
  }) async {
    final current = await ensureLoaded(sessionId);
    if (!_isCurrent(isCurrent)) throw _cancelledFailure();
    final next = transform(current);
    if (identical(next, current)) return;
    await visualRepository.save(next);
    if (isCurrent != null && !_isCurrent(isCurrent)) {
      if (!_writesBlocked) {
        await visualRepository.save(current);
      }
      throw _cancelledFailure();
    }
    _states[sessionId] = next;
    _notify();
    final removedPaths = _assetPaths(current)..removeAll(_assetPaths(next));
    for (final path in removedPaths) {
      await _deleteImageIfUnreferenced(path);
    }
  }

  Set<String> _assetPaths(SessionVisualState state) => {
    for (final member in state.members) ...member.referenceImagePaths,
    for (final image in state.gallery) image.imagePath,
    for (final candidate in state.candidates)
      if (candidate.status != ImageCandidateStatus.discarded)
        candidate.imagePath,
    ?state.stageBackgroundPath,
    ?state.stageSpritePath,
  };

  Future<void> _deleteImageIfUnreferenced(String path) async {
    if (_writesBlocked) return;
    final cleanup = visualRepository;
    if (cleanup is! SessionVisualImageCleanup) return;
    bool inUse() =>
        _pendingImagePaths.containsKey(path) ||
        _inFlightImageLoads.containsKey(path) ||
        _states.values.any((state) => _assetPaths(state).contains(path));
    if (_pendingImagePaths.containsKey(path) ||
        _states.values.any((state) => _assetPaths(state).contains(path))) {
      return;
    }
    if (_inFlightImageLoads.containsKey(path)) {
      _deferredImageCleanup.add(path);
      return;
    }
    try {
      final deleted = await (cleanup as SessionVisualImageCleanup)
          .deleteImageIfUnreferenced(path, inUse: inUse);
      if (deleted) {
        _imageCache.remove(path);
        _failedImagePaths.remove(path);
      }
    } catch (_) {}
  }

  Future<T> _saveImageWhileLocked<T>(
    Uint8List bytes,
    Future<T> Function(String path) action,
  ) async {
    if (_writesBlocked) throw _cancelledFailure();
    final path = await visualRepository.saveImageBytes(bytes);
    _pendingImagePaths[path] = (_pendingImagePaths[path] ?? 0) + 1;
    var failed = false;
    try {
      _putImageCache(path, bytes);
      return await action(path);
    } catch (_) {
      failed = true;
      rethrow;
    } finally {
      final remaining = _pendingImagePaths[path]! - 1;
      if (remaining == 0) {
        _pendingImagePaths.remove(path);
      } else {
        _pendingImagePaths[path] = remaining;
      }
      if (failed) await _deleteImageIfUnreferenced(path);
    }
  }

  Future<T> _protectImages<T>(
    Iterable<String> paths,
    Future<T> Function() action,
  ) async {
    final reserved = paths.toSet();
    for (final path in reserved) {
      _pendingImagePaths[path] = (_pendingImagePaths[path] ?? 0) + 1;
    }
    try {
      return await action();
    } finally {
      for (final path in reserved) {
        final remaining = _pendingImagePaths[path]! - 1;
        if (remaining == 0) {
          _pendingImagePaths.remove(path);
        } else {
          _pendingImagePaths[path] = remaining;
        }
      }
    }
  }

  Future<T> _withStateMutation<T>(Future<T> Function() action) async {
    final previous = _stateMutationTail;
    final completed = Completer<void>();
    _stateMutationTail = completed.future;
    try {
      await previous;
      return await action();
    } finally {
      completed.complete();
    }
  }

  bool _isCurrent(bool Function()? check) {
    try {
      return !_writesBlocked && (check?.call() ?? true);
    } catch (_) {
      return false;
    }
  }

  static ImageGenerationFailure _cancelledFailure() =>
      const ImageGenerationFailure(
        ImageGenerationFailureKind.cancelled,
        '生图任务已取消',
      );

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
  }) => _updateState(sessionId, (s) => s.copyWith(autoGenerateImages: enabled));

  /// 自动为指定消息总结剧情画面与出场人物；若本会话存在尚未定妆的角色，先后台并行生成并锁定全部角色形象（带画风），再按匹配到的出场角色生成本幕配图。
  Future<bool> autoGenerateForMessage({
    required String sessionId,
    required String messageKey,
    required String sceneText,
    required String storyContextText,
    required bool Function() isCurrent,
  }) async {
    if (!_isCurrent(isCurrent)) return false;
    final key = (sessionId, messageKey);
    final existing = _autoGenerations[key];
    if (existing != null) {
      return await existing && _isCurrent(isCurrent);
    }
    late final Future<bool> generation;
    bool current() =>
        identical(_autoGenerations[key], generation) &&
        (_states[sessionId]?.autoGenerateImages ?? true) &&
        _isCurrent(isCurrent);
    generation = _autoGenerateForMessage(
      sessionId: sessionId,
      messageKey: messageKey,
      sceneText: sceneText,
      storyContextText: storyContextText,
      isCurrent: current,
    );
    _autoGenerations[key] = generation;
    try {
      return await generation && current();
    } finally {
      if (identical(_autoGenerations[key], generation)) {
        _autoGenerations.remove(key);
      }
    }
  }

  Future<bool> _autoGenerateForMessage({
    required String sessionId,
    required String messageKey,
    required String sceneText,
    required String storyContextText,
    required bool Function() isCurrent,
  }) async {
    final trimmed = sceneText.trim();
    if (trimmed.isEmpty) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidRequest,
        '没有可用于提炼的剧情内容',
      );
    }
    final state = await ensureLoaded(sessionId);
    if (!_isCurrent(isCurrent) || !state.autoGenerateImages) return false;
    if (state.imagesForMessage(messageKey).isNotEmpty ||
        state.candidates.any(
          (candidate) =>
              candidate.messageKey == messageKey &&
              candidate.status != ImageCandidateStatus.discarded,
        )) {
      return true;
    }
    final config = await configRepository.load();
    if (!_isCurrent(isCurrent)) return false;
    if (config.activeProfile?.isReady != true) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.notConfigured,
        '尚未配置图像生成接口，请前往「工坊 → 图像生成」完成配置',
      );
    }

    final ext = extractor;
    if (ext == null) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.notConfigured,
        '当前会话没有可用的画面提炼模型',
      );
    }

    final existingTask = tasksForMessage(
      sessionId,
      messageKey,
    ).where((task) => task._active && _isCurrent(task.isCurrent)).firstOrNull;
    if (existingTask != null) {
      return _waitForCurrentTask(existingTask, isCurrent);
    }
    // 首次或画风/角色尚为空时，先从世界观与设定提炼画风与角色
    var latest = state;
    if (latest.members.isEmpty || latest.stylePrompt.trim().isEmpty) {
      await extractAndMergeCast(
        sessionId: sessionId,
        contextText: storyContextText,
        isCurrent: isCurrent,
      );
      if (!_isCurrent(isCurrent)) return false;
      latest = stateOf(sessionId);
    }

    // 后台一次将所有尚未绑定定妆照的角色生成形象并锁定（自动带入会话固定画风）
    final portraitTasks = <ImageGenerationTask>[];
    for (final member in latest.members) {
      if (!_isCurrent(isCurrent)) return false;
      if (member.hasReferenceImage) continue;
      final alreadyRunning = _tasks
          .where(
            (task) =>
                task.sessionId == sessionId &&
                task.bindToMemberId == member.id &&
                task._active &&
                _isCurrent(task.isCurrent),
          )
          .firstOrNull;
      if (alreadyRunning != null) {
        portraitTasks.add(alreadyRunning);
        continue;
      }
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
        isCurrent: isCurrent,
      );
      portraitTasks.add(task);
    }

    // 同时让 AI 总结本幕剧情画面与出场人物
    final extracted = await ext.extractScenePrompt(
      sceneText: trimmed,
      knownCast: latest.members,
      stylePrompt: latest.stylePrompt,
      isCurrent: isCurrent,
    );
    if (!_isCurrent(isCurrent)) return false;
    if (extracted == null || extracted.prompt.trim().isEmpty) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        '没有从这条消息中提炼出可用于生成的画面描述',
      );
    }
    await saveScenePromptDraft(
      sessionId: sessionId,
      messageKey: messageKey,
      prompt: extracted.prompt,
      isCurrent: isCurrent,
    );
    if (!_isCurrent(isCurrent)) return false;

    // 若有刚提交的角色定妆照，等待其完成以便配图直接带上最新锁定参考图
    for (final task in portraitTasks) {
      if (!await _waitForCurrentTask(task, isCurrent)) return false;
    }

    if (!_isCurrent(isCurrent)) return false;
    final refreshed = stateOf(sessionId);
    final matchedIds = <String>[];
    for (final name in extracted.presentNames) {
      for (final m in refreshed.members) {
        if (m.matchesName(name) && !matchedIds.contains(m.id)) {
          matchedIds.add(m.id);
        }
      }
    }
    final sceneTask = enqueue(
      sessionId: sessionId,
      prompt: extracted.prompt,
      aspectRatio: ImageAspectRatio.fromId(refreshed.defaultAspectRatioId),
      messageKey: messageKey,
      castMemberIds: matchedIds,
      isCurrent: isCurrent,
    );
    return _waitForCurrentTask(sceneTask, isCurrent);
  }

  Future<bool> _waitForCurrentTask(
    ImageGenerationTask task,
    bool Function() isCurrent,
  ) async {
    await task._completion.future;
    if (!_isCurrent(isCurrent)) return false;
    if (task.status == ImageGenerationTaskStatus.failed) {
      throw task.failure ??
          ImageGenerationFailure(
            ImageGenerationFailureKind.unknown,
            task.errorMessage ?? '生图任务失败',
          );
    }
    if (task.status != ImageGenerationTaskStatus.completed) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.unknown,
        '生图任务未完成',
      );
    }
    return true;
  }

  /// 持久化某条消息（或默认草稿）的画面提示词，重新打开工作室弹窗时自动恢复。
  Future<void> saveScenePromptDraft({
    required String sessionId,
    String? messageKey,
    required String prompt,
    bool Function()? isCurrent,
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
  }, isCurrent: isCurrent);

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
    await _protectImages(
      member.referenceImagePaths,
      () => _updateState(sessionId, (s) {
        final list = [...s.members];
        final idx = list.indexWhere((m) => m.id == id);
        if (idx >= 0) {
          list[idx] = member;
        } else {
          list.add(member);
        }
        return s.copyWith(members: list);
      }),
    );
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
    return _withStateMutation(() async {
      return _saveImageWhileLocked(bytes, (relative) async {
        await _updateStateWhileLocked(
          sessionId,
          (state) => _bindReference(state, memberId, relative),
        );
        return relative;
      });
    });
  }

  /// 将已有相对路径（例如刚生成的图）绑定为某角色主定妆参考图。
  Future<void> bindImagePathToMember({
    required String sessionId,
    required String memberId,
    required String imagePath,
  }) => _protectImages(
    [imagePath],
    () => _updateState(
      sessionId,
      (state) => _bindReference(state, memberId, imagePath),
    ),
  );

  SessionVisualState _bindReference(
    SessionVisualState state,
    String memberId,
    String imagePath,
  ) {
    if (state.memberById(memberId) == null) throw _cancelledFailure();
    final list = [
      for (final m in state.members)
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
    return state.copyWith(members: list);
  }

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
    bool Function()? isCurrent,
  }) => _withStateMutation(() async {
    final state = await ensureLoaded(sessionId);
    if (!_isCurrent(isCurrent)) return;
    final members = [...state.members];
    final saved = <String>{};
    Future<List<String>> references(Uint8List? bytes) async {
      if (bytes == null || bytes.isEmpty) return const [];
      if (!_isCurrent(isCurrent)) throw _cancelledFailure();
      final path = await visualRepository.saveImageBytes(bytes);
      if (saved.add(path)) {
        _pendingImagePaths[path] = (_pendingImagePaths[path] ?? 0) + 1;
      }
      _putImageCache(path, bytes);
      return [path];
    }

    try {
      if (characterName.trim().isNotEmpty &&
          !members.any((member) => member.matchesName(characterName))) {
        Uint8List? portrait;
        if (characterPortraitPath != null && characterPortraitPath.isNotEmpty) {
          final file = File(characterPortraitPath);
          if (await file.exists()) portrait = await file.readAsBytes();
        }
        members.add(
          VisualCastMember(
            id: 'cast-${DateTime.now().millisecondsSinceEpoch}-${++_sequence}',
            name: characterName.trim(),
            role: VisualCastRole.character,
            appearancePrompt: characterAppearance.trim(),
            referenceImagePaths: await references(portrait),
            sourceTag: 'card-main',
          ),
        );
      }
      if (personaName != null &&
          personaName.trim().isNotEmpty &&
          !members.any(
            (member) =>
                member.role == VisualCastRole.protagonist ||
                member.matchesName(personaName),
          )) {
        members.add(
          VisualCastMember(
            id: 'cast-${DateTime.now().millisecondsSinceEpoch}-${++_sequence}',
            name: personaName.trim(),
            aliases: const ['我', '主角'],
            role: VisualCastRole.protagonist,
            appearancePrompt: personaAppearance.trim(),
            referenceImagePaths: await references(personaAvatarBytes),
            sourceTag: 'persona',
          ),
        );
      }
      if (members.length != state.members.length) {
        await _updateStateWhileLocked(
          sessionId,
          (current) => current.copyWith(members: members),
          isCurrent: isCurrent,
        );
      }
    } catch (_) {
      for (final path in saved) {
        final remaining = _pendingImagePaths[path]! - 1;
        if (remaining == 0) {
          _pendingImagePaths.remove(path);
        } else {
          _pendingImagePaths[path] = remaining;
        }
        await _deleteImageIfUnreferenced(path);
      }
      rethrow;
    }
    for (final path in saved) {
      final remaining = _pendingImagePaths[path]! - 1;
      if (remaining == 0) {
        _pendingImagePaths.remove(path);
      } else {
        _pendingImagePaths[path] = remaining;
      }
    }
  });

  /// 调用当前文本模型从世界观、世界书与剧情中提炼固定画风与新角色，自动合入会话视觉状态。
  Future<List<VisualCastMember>> extractAndMergeCast({
    required String sessionId,
    required String contextText,
    bool Function()? isCurrent,
  }) async {
    final ext = extractor;
    if (ext == null) return const [];
    final current = await ensureLoaded(sessionId);
    if (!_isCurrent(isCurrent)) return const [];
    final bundle = await ext.extractCastBundle(
      contextText: contextText,
      existingNames: [for (final m in current.members) m.name],
      existingStylePrompt: current.stylePrompt,
      isCurrent: isCurrent,
    );
    if (isCurrent != null && !_isCurrent(isCurrent)) return const [];
    final added = <VisualCastMember>[];
    await _updateState(sessionId, (latest) {
      final members = [...latest.members];
      for (final item in bundle.characters) {
        final index = members.indexWhere(
          (member) => member.matchesName(item.name),
        );
        if (index >= 0) {
          final member = members[index];
          if (member.appearancePrompt.isNotEmpty ||
              item.appearancePrompt.isEmpty) {
            continue;
          }
          members[index] = member.copyWith(
            aliases: {...member.aliases, ...item.aliases}.toList(),
            appearancePrompt: item.appearancePrompt,
          );
          added.add(members[index]);
        } else {
          final created = VisualCastMember(
            id: 'cast-${DateTime.now().millisecondsSinceEpoch}-${++_sequence}',
            name: item.name,
            aliases: item.aliases,
            role: item.role,
            appearancePrompt: item.appearancePrompt,
            sourceTag: 'extracted',
          );
          members.add(created);
          added.add(created);
        }
      }
      final fillStyle =
          latest.stylePrompt.trim().isEmpty &&
          bundle.stylePrompt.trim().isNotEmpty;
      if (!fillStyle && added.isEmpty) return latest;
      return latest.copyWith(
        members: members,
        stylePrompt: fillStyle ? bundle.stylePrompt.trim() : null,
      );
    }, isCurrent: isCurrent);
    return added;
  }

  /// 将某张生成图设为当前会话的视觉小说舞台背景或立绘（传 null 清空）。
  Future<void> setStageOverride({
    required String sessionId,
    String? backgroundPath,
    bool clearBackground = false,
    String? spritePath,
    bool clearSprite = false,
  }) => _protectImages([?backgroundPath, ?spritePath], () async {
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
  });

  Future<void> deleteGeneratedImage(String sessionId, String imageId) =>
      _updateState(sessionId, (s) {
        final target = s.gallery.where((g) => g.id == imageId).firstOrNull;
        final candidateId = target?.candidateId;
        return s.copyWith(
          gallery: [
            for (final g in s.gallery)
              if (g.id != imageId) g,
          ],
          candidates: candidateId == null
              ? null
              : [
                  for (final candidate in s.candidates)
                    if (candidate.id == candidateId &&
                        candidate.status == ImageCandidateStatus.adopted)
                      candidate.copyWith(status: ImageCandidateStatus.discarded)
                    else
                      candidate,
                ],
          clearStageBackground:
              target != null && s.stageBackgroundPath == target.imagePath,
          clearStageSprite:
              target != null && s.stageSpritePath == target.imagePath,
        );
      });

  Future<void> deleteSession(String sessionId) async {
    if (_writesBlocked) return;
    _autoGenerations.removeWhere((key, _) => key.$1 == sessionId);
    final removedTasks = _tasks.where((t) => t.sessionId == sessionId).toList();
    for (final task in removedTasks) {
      _cancelTask(task);
    }
    _tasks.removeWhere((t) => t.sessionId == sessionId);
    _queue.removeWhere((t) => t.sessionId == sessionId);
    _notify();
    await _withStateMutation(() async {
      if (_writesBlocked) return;
      final state = await ensureLoaded(sessionId);
      if (_writesBlocked) return;
      await visualRepository.deleteSession(sessionId);
      _states.remove(sessionId);
      for (final path in _assetPaths(state)) {
        await _deleteImageIfUnreferenced(path);
      }
    });
    _notify();
  }

  void dismissTask(String taskId) {
    final task = _tasks.where((item) => item.id == taskId).firstOrNull;
    if (task != null) _cancelTask(task);
    _tasks.removeWhere((t) => t.id == taskId);
    _queue.removeWhere((t) => t.id == taskId);
    _pump();
    _notify();
  }

  void _cancelTask(ImageGenerationTask task) {
    if (!task._active) return;
    task.cancelled = true;
    task.failure ??= _cancelledFailure();
    task.errorMessage ??= task.failure!.message;
    task.status = ImageGenerationTaskStatus.failed;
    if (!task._completion.isCompleted) task._completion.complete();
  }

  /// 提交一个异步并行生图任务，立即返回不阻塞聊天界面。
  ImageGenerationTask enqueue({
    required String sessionId,
    required String prompt,
    ImageAspectRatio aspectRatio = ImageAspectRatio.portrait34,
    String? messageKey,
    List<String> castMemberIds = const [],
    bool isPortraitSheet = false,
    VisualAssetKind? assetKind,
    int? seed,
    bool? autoAdopt,
    String? bindToMemberId,
    bool Function()? isCurrent,
  }) {
    if (!_isCurrent(isCurrent)) throw _cancelledFailure();
    final state = stateOf(sessionId);
    final names = [
      for (final id in castMemberIds)
        if (state.memberById(id) case final m?) m.name,
    ];
    final resolvedKind =
        assetKind ??
        (isPortraitSheet
            ? VisualAssetKind.identity
            : VisualAssetKind.finalImage);
    final resolvedAutoAdopt = autoAdopt ?? (bindToMemberId != null);
    final task = ImageGenerationTask(
      id: 'img-task-${DateTime.now().millisecondsSinceEpoch}-${++_sequence}',
      sessionId: sessionId,
      prompt: prompt.trim(),
      aspectRatio: aspectRatio,
      messageKey: messageKey,
      castMemberIds: List.unmodifiable(castMemberIds),
      castMemberNames: List.unmodifiable(names),
      isPortraitSheet: isPortraitSheet,
      assetKind: resolvedKind,
      seed: seed ?? (100000 + _seedRandom.nextInt(900000000)),
      autoAdopt: resolvedAutoAdopt,
      bindToMemberId: bindToMemberId,
      isCurrent: isCurrent,
    );
    _tasks.insert(0, task);
    _trimTasks();
    _queue.addLast(task);
    _notify();
    _pump();
    return task;
  }

  void _trimTasks() {
    while (_tasks.length > 30) {
      final index = _tasks.lastIndexWhere((task) => !task._active);
      if (index < 0) break;
      _tasks.removeAt(index);
    }
  }

  void _pump() {
    while (!_writesBlocked && _activeCount < maxConcurrent && _queue.isNotEmpty) {
      final task = _queue.removeFirst();
      if (task.status != ImageGenerationTaskStatus.queued) continue;
      _activeCount++;
      task.status = ImageGenerationTaskStatus.running;
      _notify();
      unawaited(_execute(task));
    }
  }

  /// 采用指定候选图：写入会话画廊并按资产类型更新角色绑定或舞台主图。
  Future<SessionGeneratedImage?> adoptCandidate(
    String sessionId,
    String candidateId,
  ) async {
    SessionGeneratedImage? record;
    await _updateState(sessionId, (state) {
      final target = state.candidates
          .where((item) => item.id == candidateId)
          .firstOrNull;
      if (target == null || target.status != ImageCandidateStatus.ready) {
        record = state.gallery
            .where((item) => item.candidateId == candidateId)
            .firstOrNull;
        return state;
      }
      final next = _adopt(state, target);
      record = next.gallery.first;
      return next;
    });
    return record;
  }

  SessionVisualState _adopt(
    SessionVisualState state,
    ImageGenerationCandidate currentTarget,
  ) {
    final adoptedAt = DateTime.now().toUtc();
    final record = SessionGeneratedImage(
      id: 'img-${adoptedAt.millisecondsSinceEpoch}-${++_sequence}',
      imagePath: currentTarget.imagePath,
      prompt: currentTarget.prompt,
      createdAt: currentTarget.createdAt,
      messageKey: currentTarget.messageKey,
      aspectRatioId: currentTarget.aspectRatioId,
      castMemberIds: currentTarget.castMemberIds,
      castMemberNames: currentTarget.castMemberNames,
      isPortraitSheet: currentTarget.kind == VisualAssetKind.identity,
      assetKind: currentTarget.kind,
      seed: currentTarget.seed,
      modelId: currentTarget.modelId,
      finalPrompt: currentTarget.finalPrompt,
      referenceHashes: currentTarget.referenceHashes,
      candidateId: currentTarget.id,
    );
    final updatedCandidates = [
      for (final c in state.candidates)
        if (c.id == currentTarget.id)
          c.copyWith(status: ImageCandidateStatus.adopted, adoptedAt: adoptedAt)
        else
          c,
    ];
    final isScene = currentTarget.kind == VisualAssetKind.scene;
    final isAutomaticPortrait =
        currentTarget.kind == VisualAssetKind.identity &&
        currentTarget.targetMemberId != null;
    final updatedMembers = [
      for (final member in state.members)
        if (member.id == currentTarget.targetMemberId)
          member.copyWith(
            referenceImagePaths: [
              currentTarget.imagePath,
              for (final path in member.referenceImagePaths)
                if (path != currentTarget.imagePath) path,
            ].take(2).toList(growable: false),
          )
        else
          member,
    ];
    return state.copyWith(
      candidates: updatedCandidates,
      gallery: [record, ...state.gallery].take(80).toList(),
      members: updatedMembers,
      stageBackgroundPath: isScene ? currentTarget.imagePath : null,
      stageSpritePath: isScene || isAutomaticPortrait
          ? null
          : currentTarget.imagePath,
    );
  }

  /// 放弃指定候选图，不进入画廊也不覆盖舞台与参考图。
  Future<void> discardCandidate(String sessionId, String candidateId) =>
      _updateState(sessionId, (s) {
        final updated = [
          for (final c in s.candidates)
            if (c.id == candidateId && c.status == ImageCandidateStatus.ready)
              c.copyWith(status: ImageCandidateStatus.discarded)
            else
              c,
        ];
        return s.copyWith(candidates: updated);
      });

  Future<void> _execute(ImageGenerationTask task) async {
    bool current() => !task.cancelled && _isCurrent(task.isCurrent);
    try {
      if (!current()) throw _cancelledFailure();
      final config = await configRepository.load();
      if (!current()) throw _cancelledFailure();
      final profile = config.activeProfile;
      if (profile == null || !profile.isReady) {
        throw const ImageGenerationFailure(
          ImageGenerationFailureKind.notConfigured,
          '尚未配置图像生成接口，请前往「工坊 → 图像生成」完成配置',
        );
      }
      final state = await ensureLoaded(task.sessionId);
      if (!current()) throw _cancelledFailure();
      final references = <ImageReferenceInput>[];
      final referenceHashes = <String>[];
      final appearanceLines = <String>[];
      for (final memberId in task.castMemberIds) {
        final member = state.memberById(memberId);
        if (member == null) continue;
        if (member.appearancePrompt.trim().isNotEmpty) {
          appearanceLines.add(
            '${member.name}：${member.appearancePrompt.trim()}',
          );
        }
        if (profile.protocol.supportsReferenceImages &&
            member.referenceImagePaths.isNotEmpty &&
            references.length < profile.protocol.maxReferenceImages) {
          final bytes = await loadImageBytes(member.referenceImagePaths.first);
          if (!current()) throw _cancelledFailure();
          if (bytes != null && bytes.isNotEmpty) {
            referenceHashes.add(
              sha256.convert(bytes).toString().substring(0, 16),
            );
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
      final pinnedSeed = task.seed ?? (100000 + _seedRandom.nextInt(900000000));

      if (!current()) throw _cancelledFailure();
      final result = await adapter.generate(
        profile: profile,
        request: ImageGenerationRequest(
          prompt: composedPrompt,
          negativePrompt: negative,
          aspectRatio: task.aspectRatio,
          references: references,
          seed: pinnedSeed,
        ),
      );
      if (!current()) throw _cancelledFailure();
      await _withStateMutation(() async {
        if (!current()) throw _cancelledFailure();
        await _saveImageWhileLocked(result.bytes, (imagePath) async {
          final now = DateTime.now().toUtc();
          final resolvedSeed = result.seed ?? pinnedSeed;
          final resolvedFinalPrompt =
              result.revisedPrompt?.trim().isNotEmpty == true
              ? result.revisedPrompt!.trim()
              : composedPrompt;
          final candidate = ImageGenerationCandidate(
            id: 'cand-${now.millisecondsSinceEpoch}-${++_sequence}',
            kind: task.assetKind,
            imagePath: imagePath,
            prompt: task.prompt,
            finalPrompt: resolvedFinalPrompt,
            modelId: profile.modelId,
            seed: resolvedSeed,
            referenceHashes: List.unmodifiable(referenceHashes),
            status: ImageCandidateStatus.ready,
            aspectRatioId: task.aspectRatio.id,
            messageKey: task.messageKey,
            castMemberIds: task.castMemberIds,
            castMemberNames: task.castMemberNames,
            targetMemberId: task.bindToMemberId,
            createdAt: now,
          );
          late SessionVisualState next;
          await _updateStateWhileLocked(task.sessionId, (state) {
            final pending = state.copyWith(
              candidates: [candidate, ...state.candidates].take(60).toList(),
            );
            next = task.autoAdopt ? _adopt(pending, candidate) : pending;
            return next;
          }, isCurrent: current);
          task.resultCandidate = next.candidates.first;
          if (task.autoAdopt) task.resultImage = next.gallery.first;
        });
      });
      if (!task.cancelled) task.status = ImageGenerationTaskStatus.completed;
    } on ImageGenerationFailure catch (error) {
      task.failure = error;
      task.status = ImageGenerationTaskStatus.failed;
      task.errorMessage = error.message;
    } catch (error) {
      task.failure = ImageGenerationFailure(
        ImageGenerationFailureKind.unknown,
        '生成失败：$error',
      );
      task.status = ImageGenerationTaskStatus.failed;
      task.errorMessage = '生成失败：$error';
    } finally {
      if (_activeCount > 0) _activeCount--;
      if (!task._completion.isCompleted) task._completion.complete();
      _trimTasks();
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

  void _notifyOutsideBuild() {
    if (_disposed) return;
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        scheduler.addPostFrameCallback((_) {
          if (!_disposed) _notify();
        });
        return;
      }
    } on AssertionError {
      // 纯 Dart 环境未初始化 SchedulerBinding 时直接同步通知。
    }
    _notify();
  }

  void _cancelAllTasks() {
    _autoGenerations.clear();
    for (final task in _tasks) {
      _cancelTask(task);
    }
    _queue.clear();
  }

  @override
  void pauseForBackup() {
    if (_retiredAfterRestore || _writesFrozen) return;
    _writesFrozen = true;
    _cancelAllTasks();
    _notifyOutsideBuild();
  }

  @override
  Future<void> drainForBackup() async {
    if (!_writesFrozen || _retiredAfterRestore) return;
    while (true) {
      final tail = _stateMutationTail;
      await tail.catchError((_) {});
      final pending = [
        for (final task in _tasks)
          if (!task._completion.isCompleted)
            task._completion.future.catchError((_) {}),
      ];
      if (pending.isNotEmpty) {
        await Future.wait<void>(pending);
      }
      if (identical(_stateMutationTail, tail)) break;
    }
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (_retiredAfterRestore || _disposed) return;
    _writesFrozen = false;
    _notifyOutsideBuild();
  }

  @override
  void retireAfterRestore() {
    _retiredAfterRestore = true;
    _writesFrozen = true;
    _cancelAllTasks();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelAllTasks();
    super.dispose();
  }
}

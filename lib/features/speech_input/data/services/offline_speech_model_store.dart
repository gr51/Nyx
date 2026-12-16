// 管理离线语音模型包的本地存储、分镜像下载、进度通知、启用切换与删除。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/offline_speech_model.dart';

final class OfflineSpeechDownloadState {
  const OfflineSpeechDownloadState({
    required this.receivedBytes,
    required this.totalBytes,
  });

  final int receivedBytes;
  final int totalBytes;

  double get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
}

final class OfflineSpeechModelStore extends ChangeNotifier {
  OfflineSpeechModelStore._();

  static final OfflineSpeechModelStore instance = OfflineSpeechModelStore._();

  Directory? _rootDir;
  bool _loaded = false;
  String? _activeModelId;
  final Set<String> _installedIds = <String>{};
  final Map<String, OfflineSpeechDownloadState> _downloads =
      <String, OfflineSpeechDownloadState>{};
  final Map<String, String> _errors = <String, String>{};
  final Map<String, _ActiveDownload> _activeDownloads =
      <String, _ActiveDownload>{};

  bool get loaded => _loaded;
  String? get activeModelId => _activeModelId;
  bool isInstalled(String id) => _installedIds.contains(id);
  OfflineSpeechDownloadState? downloadState(String id) => _downloads[id];
  bool isDownloading(String id) => _downloads.containsKey(id);
  String? errorFor(String id) => _errors[id];

  OfflineSpeechModelSpec? get activeModel {
    final id = _activeModelId;
    if (id == null || !_installedIds.contains(id)) return null;
    return findOfflineSpeechModel(id);
  }

  Future<Directory> _ensureRootDir() async {
    final existing = _rootDir;
    if (existing != null) return existing;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/speech-models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _rootDir = dir;
    return dir;
  }

  Future<Directory> modelDirectory(String id) async {
    final root = await _ensureRootDir();
    return Directory('${root.path}/$id');
  }

  Future<void> refresh() async {
    final root = await _ensureRootDir();
    final installed = <String>{};
    for (final spec in offlineSpeechModels) {
      final dir = Directory('${root.path}/${spec.id}');
      if (await _isComplete(dir, spec)) {
        installed.add(spec.id);
      }
    }
    String? savedActive = await _readActiveId(root);
    if (savedActive != null && !installed.contains(savedActive)) {
      savedActive = null;
    }
    _installedIds
      ..clear()
      ..addAll(installed);
    _activeModelId = savedActive;
    _loaded = true;
    notifyListeners();
  }

  Future<bool> _isComplete(Directory dir, OfflineSpeechModelSpec spec) async {
    if (!await dir.exists()) return false;
    for (final file in spec.files) {
      final target = File('${dir.path}/${file.filename}');
      if (!await target.exists()) return false;
      final length = await target.length();
      if (length <= 0) return false;
    }
    return true;
  }

  Future<String?> _readActiveId(Directory root) async {
    final config = File('${root.path}/config.json');
    if (!await config.exists()) return null;
    try {
      final decoded = jsonDecode(await config.readAsString());
      if (decoded is Map<String, dynamic>) {
        final raw = decoded['activeModelId'];
        if (raw is String && raw.isNotEmpty) return raw;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> _writeActiveId(String? id) async {
    final root = await _ensureRootDir();
    final config = File('${root.path}/config.json');
    await config.writeAsString(jsonEncode({'activeModelId': id}));
  }

  /// 切换当前启用的离线模型；传 null 表示仅使用系统语音识别。
  Future<void> setActiveModel(String? id) async {
    if (!_loaded) await refresh();
    if (id != null && !_installedIds.contains(id)) return;
    _activeModelId = id;
    await _writeActiveId(id);
    notifyListeners();
  }

  Future<void> download(OfflineSpeechModelSpec spec) async {
    if (_activeDownloads.containsKey(spec.id)) return;
    if (!_loaded) await refresh();
    final dir = await modelDirectory(spec.id);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final task = _ActiveDownload();
    _activeDownloads[spec.id] = task;
    _errors.remove(spec.id);
    _downloads[spec.id] = OfflineSpeechDownloadState(
      receivedBytes: 0,
      totalBytes: spec.totalBytes,
    );
    notifyListeners();

    try {
      var completedBytes = 0;
      for (final fileSpec in spec.files) {
        if (task.cancelled) throw _DownloadCancelled();
        final target = File('${dir.path}/${fileSpec.filename}');
        if (await target.exists() && await target.length() == fileSpec.bytes) {
          completedBytes += fileSpec.bytes;
          _updateProgress(spec.id, completedBytes, spec.totalBytes);
          continue;
        }
        await _downloadFile(
          spec: spec,
          fileSpec: fileSpec,
          target: target,
          task: task,
          onProgress: (fileReceived) {
            _updateProgress(
              spec.id,
              completedBytes + fileReceived,
              spec.totalBytes,
            );
          },
        );
        completedBytes += fileSpec.bytes;
        _updateProgress(spec.id, completedBytes, spec.totalBytes);
      }

      if (task.cancelled) throw _DownloadCancelled();
      _installedIds.add(spec.id);
      if (_activeModelId == null) {
        _activeModelId = spec.id;
        await _writeActiveId(spec.id);
      }
    } on _DownloadCancelled {
      // 用户主动取消，不记录错误。
    } catch (error) {
      _errors[spec.id] = '下载失败，请检查网络后重试';
      debugPrint('OfflineSpeechModelStore download(${spec.id}) failed: $error');
    } finally {
      _activeDownloads.remove(spec.id);
      _downloads.remove(spec.id);
      task.close();
      notifyListeners();
    }
  }

  void cancelDownload(String id) {
    final task = _activeDownloads[id];
    if (task == null) return;
    task.cancel();
    _downloads.remove(id);
    notifyListeners();
  }

  Future<void> deleteModel(String id) async {
    cancelDownload(id);
    final dir = await modelDirectory(id);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    _installedIds.remove(id);
    _errors.remove(id);
    if (_activeModelId == id) {
      _activeModelId = _installedIds.isEmpty ? null : _installedIds.first;
      await _writeActiveId(_activeModelId);
    }
    notifyListeners();
  }

  void _updateProgress(String id, int received, int total) {
    if (!_downloads.containsKey(id)) return;
    _downloads[id] = OfflineSpeechDownloadState(
      receivedBytes: received,
      totalBytes: total,
    );
    notifyListeners();
  }

  Future<void> _downloadFile({
    required OfflineSpeechModelSpec spec,
    required OfflineSpeechModelFile fileSpec,
    required File target,
    required _ActiveDownload task,
    required void Function(int receivedBytes) onProgress,
  }) async {
    Object? lastError;
    for (final uri in spec.urlsFor(fileSpec.filename)) {
      if (task.cancelled) throw _DownloadCancelled();
      final part = File('${target.path}.part');
      IOSink? sink;
      try {
        if (await part.exists()) await part.delete();
        final request = http.Request('GET', uri);
        final response = await task.client.send(request);
        if (response.statusCode != 200) {
          throw HttpException('HTTP ${response.statusCode}', uri: uri);
        }
        sink = part.openWrite();
        var received = 0;
        var lastNotified = 0;
        await for (final chunk in response.stream) {
          if (task.cancelled) {
            throw _DownloadCancelled();
          }
          sink.add(chunk);
          received += chunk.length;
          if (received - lastNotified >= 131072) {
            lastNotified = received;
            onProgress(received);
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;
        if (received <= 0) {
          throw const FileSystemException('Downloaded file is empty');
        }
        if (await target.exists()) await target.delete();
        await part.rename(target.path);
        return;
      } on _DownloadCancelled {
        await _cleanupPart(sink, part);
        rethrow;
      } catch (error) {
        await _cleanupPart(sink, part);
        lastError = error;
      }
    }
    throw lastError ?? Exception('Failed to download ${fileSpec.filename}');
  }

  Future<void> _cleanupPart(IOSink? sink, File part) async {
    try {
      await sink?.close();
    } catch (_) {}
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {}
  }
}

final class _ActiveDownload {
  final http.Client client = http.Client();
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    client.close();
  }

  void close() {
    client.close();
  }
}

final class _DownloadCancelled implements Exception {}

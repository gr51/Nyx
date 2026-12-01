// 为全量恢复持久化受限槽位计划，并按可信目标与占位状态重放文件回滚。
part of 'backup_publication.dart';

final class _RecoverySlot {
  const _RecoverySlot(
    this.archivePath,
    this.kind,
    this.staged,
    this.destination,
  );
  final String archivePath;
  final BackupReplacementKind kind;
  final bool staged;
  final bool destination;
}

final class _RecoveryPlan {
  const _RecoveryPlan(this.slots);
  static const fileName = 'file-publication-plan.json';
  static const _tempName = 'file-publication-plan.pending';
  static const maxBytes = 16 * 1024 * 1024;
  final List<_RecoverySlot> slots;

  static _RecoverySlot _readSlot(Object? value, int index) {
    final row = strictObject(value, {
      'slot',
      'archivePath',
      'kind',
      'stagedExists',
      'destinationExists',
    });
    final path = row['archivePath'];
    if (row['slot'] is! int ||
        row['slot'] != index ||
        path is! String ||
        row['stagedExists'] is! bool ||
        row['destinationExists'] is! bool) {
      throw const FormatException('Invalid file recovery plan slot');
    }
    final kind = switch (row['kind']) {
      'file' => BackupReplacementKind.file,
      'directory' => BackupReplacementKind.directory,
      _ => throw const FormatException('Invalid file recovery plan kind'),
    };
    return _RecoverySlot(
      path,
      kind,
      row['stagedExists'] as bool,
      row['destinationExists'] as bool,
    );
  }

  Future<void> persist(Directory root) async {
    final bytes = utf8.encode(
      jsonEncode({
        'format': 'nyx-file-publication',
        'version': 1,
        'slots': [
          for (var i = 0; i < slots.length; i++)
            {
              'slot': i,
              'archivePath': slots[i].archivePath,
              'kind': slots[i].kind.name,
              'stagedExists': slots[i].staged,
              'destinationExists': slots[i].destination,
            },
        ],
      }),
    );
    if (bytes.length > maxBytes) {
      throw const FormatException('File recovery plan is too large');
    }
    final pending = File.fromUri(root.uri.resolve(_tempName));
    final file = File.fromUri(root.uri.resolve(fileName));
    if (await FileSystemEntity.type(pending.path, followLinks: false) !=
            FileSystemEntityType.notFound ||
        await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
      throw const FileSystemException('File recovery plan already exists');
    }
    await pending.writeAsBytes(bytes, flush: true);
    // 只有完整写入并 flush 的计划能成为完成计划；此 rename 前不移动 live。
    await pending.rename(file.path);
  }

  static Future<_RecoveryPlan?> read(Directory root) async {
    await _checkRecoveryAncestors(root);
    final file = File.fromUri(root.uri.resolve(fileName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (await FileSystemEntity.type(root.path, followLinks: false) ==
          FileSystemEntityType.directory) {
        await for (final entry in root.list(followLinks: false)) {
          // 只有尚未发布的计划临时文件可以在完成计划缺失时留存。
          final name = entry.uri.pathSegments
              .where((part) => part.isNotEmpty)
              .last;
          if (name != _tempName ||
              await FileSystemEntity.type(entry.path, followLinks: false) !=
                  FileSystemEntityType.file) {
            throw const FormatException('File recovery plan is missing');
          }
        }
      }
      return null;
    }
    if (type != FileSystemEntityType.file) {
      throw const FormatException('Invalid file recovery plan');
    }
    final bytes = <int>[];
    await for (final chunk in file.openRead(0, maxBytes + 1)) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('File recovery plan is too large');
      }
      bytes.addAll(chunk);
    }
    final doc = strictObject(
      decodeStrictJson(bytes, maxBytes: maxBytes, maxDepth: 8),
      {'format', 'version', 'slots'},
    );
    if (doc['format'] != 'nyx-file-publication' ||
        doc['version'] is! int ||
        doc['version'] != 1 ||
        doc['slots'] is! List ||
        (doc['slots'] as List).length > 60000) {
      throw const FormatException('Invalid file recovery plan');
    }
    final slots = <_RecoverySlot>[];
    final rows = doc['slots'] as List;
    for (var i = 0; i < rows.length; i++) {
      slots.add(_readSlot(rows[i], i));
    }
    _checkRecoveryNames(slots.map((slot) => slot.archivePath).toList());
    return _RecoveryPlan(List.unmodifiable(slots));
  }
}

/// 只允许互不重叠的相对名字；计划永远没有绝对目标路径。
void _checkRecoveryNames(List<String> paths) {
  if (paths.length > 60000) {
    throw const FormatException('Too many file recovery areas');
  }
  final sorted = <String>[];
  for (final path in paths) {
    checkSafeArchivePath(path);
    if (path.length > 4096) {
      throw const FormatException('Recovery path too long');
    }
    sorted.add(path.toLowerCase());
  }
  sorted.sort();
  final seen = <String>{};
  for (final path in sorted) {
    if (!seen.add(path)) throw const FormatException('Duplicate recovery area');
    final parts = path.split('/');
    for (var i = 1; i < parts.length; i++) {
      if (seen.contains(parts.take(i).join('/'))) {
        throw const FormatException('Overlapping recovery areas');
      }
    }
  }
}

/// 检查整条祖先链，避免只拒绝末级链接却沿父目录链接越界。
Future<void> _checkRecoveryAncestors(Directory directory) async {
  var current = directory.absolute;
  while (true) {
    final type = await FileSystemEntity.type(current.path, followLinks: false);
    if (type != FileSystemEntityType.directory &&
        type != FileSystemEntityType.notFound) {
      throw const FileSystemException('Invalid recovery directory ancestor');
    }
    final parent = current.parent;
    if (parent.path == current.path) return;
    current = parent;
  }
}

String _recoveryPathKey(FileSystemEntity entity) => entity.absolute.uri
    .normalizePath()
    .toString()
    .replaceFirst(RegExp(r'/$'), '')
    .toLowerCase();

bool _recoveryPathsOverlap(String a, String b) =>
    a == b || a.startsWith('$b/') || b.startsWith('$a/');

final class _RecoverablePublication implements BackupCommit {
  _RecoverablePublication({
    required this._stageRoot,
    required this._rollbackRoot,
    required List<BackupReplacement> replacements,
  }) : _replacements = List.unmodifiable(replacements);

  final Directory _stageRoot;
  final Directory _rollbackRoot;
  final List<BackupReplacement> _replacements;
  Future<void> _pending = Future<void>.value();
  bool _rollbackStarted = false;
  bool _committed = false;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _pending.then((_) => action());
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  FileSystemEntity _previous(int index) {
    final path = '${_rollbackRoot.path}/$index.previous';
    return _replacements[index].kind == BackupReplacementKind.file
        ? File(path)
        : Directory(path);
  }

  Future<({bool staged, bool destination, bool previous})> _occupancy(
    int index,
  ) async {
    final item = _replacements[index];
    Future<bool> present(FileSystemEntity entity) async {
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return false;
      if (type != item._entityType) _invalidState();
      return true;
    }

    return (
      staged: await present(item.staged),
      destination: await present(item.destination),
      previous: await present(_previous(index)),
    );
  }

  static ({bool staged, bool destination, bool previous}) _initial(
    _RecoverySlot slot,
  ) => (staged: slot.staged, destination: slot.destination, previous: false);

  static ({bool staged, bool destination, bool previous}) _parked(
    _RecoverySlot slot,
  ) => (staged: slot.staged, destination: false, previous: slot.destination);

  static ({bool staged, bool destination, bool previous}) _installed(
    _RecoverySlot slot,
  ) => (staged: false, destination: true, previous: slot.destination);

  static Never _invalidState() =>
      throw const FileSystemException('Invalid file recovery slot state');

  Future<void> _restoreSlot(int index, _RecoverySlot slot) async {
    final item = _replacements[index];
    var state = await _occupancy(index);
    if (state == _initial(slot)) return;
    if (slot.staged && state == _installed(slot)) {
      await item.destination.rename(item.staged.path);
      // 中断时磁盘占位已经回到 parked；重试只需移回旧目标。
      state = await _occupancy(index);
    }
    if (state != _parked(slot)) _invalidState();
    if (state.previous) await _previous(index).rename(item.destination.path);
  }

  Future<BackupCommit> publish(Future<void> Function() validateStage) =>
      _serialize(() => _publish(validateStage));

  Future<BackupCommit> _publish(Future<void> Function() validateStage) async {
    if (_committed || _rollbackStarted) {
      throw StateError('File recovery publication is closed');
    }
    await _validateLayout();
    await validateStage();
    await _rollbackRoot.create(recursive: true);
    final slots = <_RecoverySlot>[];
    for (var i = 0; i < _replacements.length; i++) {
      final item = _replacements[i];
      final state = await _occupancy(i);
      if (state.previous) {
        throw const FileSystemException('File recovery slot is occupied');
      }
      // 与普通发布一致：归档没有目录内容时，用空目录替换旧目录。
      final isDirectory = item.kind == BackupReplacementKind.directory;
      if (isDirectory && !state.staged) {
        await Directory(item.staged.path).create(recursive: true);
      }
      slots.add(
        _RecoverySlot(
          item.archivePath!,
          item.kind,
          state.staged || isDirectory,
          state.destination,
        ),
      );
    }
    await _RecoveryPlan(slots).persist(_rollbackRoot);
    try {
      for (var i = 0; i < _replacements.length; i++) {
        final item = _replacements[i];
        final slot = slots[i];
        if (await _occupancy(i) != _initial(slot)) _invalidState();
        if (slot.destination) await item.destination.rename(_previous(i).path);
        if (slot.staged) {
          await item.destination.parent.create(recursive: true);
          await item.staged.rename(item.destination.path);
        }
      }
    } catch (error, stack) {
      try {
        await _rollback();
      } catch (_) {
        throw BackupCommitFailure(this);
      }
      Error.throwWithStackTrace(error, stack);
    }
    return this;
  }

  @override
  Future<void> rollback() => _serialize(_rollback);

  Future<void> _rollback() async {
    if (_committed) throw StateError('File recovery publication is committed');
    _rollbackStarted = true;
    final plan = await _RecoveryPlan.read(_rollbackRoot);
    if (plan == null) return;
    await _validateLayout();
    final slots = plan.slots;
    if (slots.length != _replacements.length) {
      throw const FormatException('File recovery area count changed');
    }
    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final item = _replacements[i];
      if (slot.archivePath != item.archivePath || slot.kind != item.kind) {
        throw const FormatException('File recovery area order or kind changed');
      }
      final state = await _occupancy(i);
      if (state != _initial(slot) &&
          state != _parked(slot) &&
          (!slot.staged || state != _installed(slot))) {
        _invalidState();
      }
    }
    for (var i = slots.length - 1; i >= 0; i--) {
      await _restoreSlot(i, slots[i]);
    }
  }

  @override
  Future<void> finalizeCommit() => _serialize(() async {
    if (_rollbackStarted) {
      throw StateError('File recovery rollback has started');
    }
    // 外层持久提交后统一移除整个工作区；参与者保留计划以及旧数据。
    _committed = true;
  });

  Future<void> _validateLayout() async {
    _checkRecoveryNames([
      for (final item in _replacements)
        item.archivePath ??
            (throw const FormatException('Missing recovery area')),
    ]);
    final stage = _recoveryPathKey(_stageRoot);
    final rollback = _recoveryPathKey(_rollbackRoot);
    if (_recoveryPathsOverlap(stage, rollback)) {
      throw const FileSystemException('Recovery roots overlap');
    }
    await _checkRecoveryAncestors(_stageRoot);
    await _checkRecoveryAncestors(_rollbackRoot);
    final destinations = <String>{};
    final parents = <String, Directory>{};
    for (final item in _replacements) {
      final expectedStage = File('${_stageRoot.path}/${item.archivePath}');
      if (_recoveryPathKey(item.staged) != _recoveryPathKey(expectedStage)) {
        throw const FileSystemException(
          'Recovery staged path does not match area',
        );
      }
      final destination = _recoveryPathKey(item.destination);
      if (!destinations.add(destination) ||
          _recoveryPathsOverlap(stage, destination) ||
          _recoveryPathsOverlap(rollback, destination)) {
        throw const FileSystemException('Recovery destination overlaps');
      }
      for (final parent in [item.staged.parent, item.destination.parent]) {
        parents[_recoveryPathKey(parent)] = parent;
      }
    }
    for (final entry in parents.entries) {
      var key = entry.key;
      while (key.contains('/')) {
        if (destinations.contains(key)) {
          throw const FileSystemException('Recovery destination overlaps');
        }
        key = key.substring(0, key.lastIndexOf('/'));
      }
      await _checkRecoveryAncestors(entry.value);
    }
  }
}

// 持久记录单个恢复事务的分区与单向决议，并在清理完成前保留恢复方向。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/backup_section.dart';

enum RestoreJournalPhase { publishing, committed, rolledBack }

/// 诊断用的遗留事务快照；[updatedAt] 取 journal 最近一次写入时间。
final class RestoreJournalInspection {
  const RestoreJournalInspection({
    required this.phase,
    required this.sections,
    required this.updatedAt,
  });

  final RestoreJournalPhase phase;
  final Set<BackupSection> sections;
  final DateTime updatedAt;
}

/// 调用者在 begin 返回后才可发布，在恢复或提交完成后才可记录终态。
/// 文件及 SQLite 的暂存内容由参与者写入 stage 与 rollback。
final class RestoreJournal {
  RestoreJournal._(this._root, this.id, this.sections, this._phase);

  static const _directoryName = 'restore-journal-v1';
  static const _format = 'nyx-restore-journal';
  static const _version = 1;
  static const _maxBytes = 16 * 1024;
  static final _random = Random.secure();
  static final _idPattern = RegExp(r'^[0-9a-f]{32}$');
  static final _temporaryPattern = RegExp(r'^journal-[0-9a-f]{32}\.tmp$');
  static Future<void> _pending = Future<void>.value();

  final Directory _root;
  final String id;
  final Set<BackupSection> sections;
  RestoreJournalPhase _phase;
  RestoreJournalPhase? _requestedDecision;

  Directory get workspace => _childDirectory(_root, id);
  Directory get stage => _childDirectory(workspace, 'stage');
  Directory get rollback => _childDirectory(workspace, 'rollback');
  RestoreJournalPhase get phase => _phase;
  File get _journal => _childFile(workspace, 'journal.json');

  /// 同一 isolate 的操作排队；跨进程操作再由固定锁文件串行。
  static Future<T> _serialize<T>(Future<T> Function() action) {
    final operation = _pending.then((_) => action());
    _pending = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  static Future<RestoreJournal> begin(
    Directory support,
    Set<BackupSection> sections,
  ) {
    final selected = Set<BackupSection>.unmodifiable(sections);
    if (selected.isEmpty) {
      throw ArgumentError.value(sections, 'sections', 'Empty restore selection');
    }
    return _serialize(() async {
      final root = (await _resolveRoot(support, create: true))!;
      return _withRootLock(root, () async {
        if (await _scanRoot(root) != null) {
          throw StateError('A restore transaction still requires recovery or cleanup');
        }
        final id = _newId();
        final journal = RestoreJournal._(
          root, id, selected, RestoreJournalPhase.publishing,
        );
        if (await _type(journal.workspace) != FileSystemEntityType.notFound) {
          throw const FileSystemException('Restore transaction ID collision');
        }
        await journal.workspace.create();
        await journal.stage.create();
        await journal.rollback.create();
        // 初始记录持久化前不把事务交给任何发布参与者。
        await journal._write(RestoreJournalPhase.publishing);
        return journal;
      });
    });
  }

  /// 校验全部目录后返回唯一事务，已决记录交给调用者仅做清理。
  /// 多条记录或任一损坏记录都阻断恢复，不能按目录顺序跳过。
  static Future<RestoreJournal?> scan(Directory support) => _serialize(() async {
    final root = await _resolveRoot(support, create: false);
    if (root == null) return null;
    return _withRootLock(root, () => _scanRoot(root));
  });

  /// 只读查看遗留事务：不取锁、不回收未发布目录，供诊断页展示。
  /// 多条或损坏记录照常抛出，由调用方显示为需要处理的状态。
  static Future<RestoreJournalInspection?> inspect(Directory support) async {
    if (await _type(support) != FileSystemEntityType.directory) return null;
    final root = _childDirectory(
      Directory(await support.resolveSymbolicLinks()), _directoryName,
    );
    if (await _type(root) == FileSystemEntityType.notFound) return null;
    await _requireDirectory(root);
    RestoreJournalInspection? found;
    await for (final entity in root.list(followLinks: false)) {
      final name = _leaf(entity);
      if (name == '.lock') continue;
      if (!_validId(name) || await _type(entity) != FileSystemEntityType.directory) {
        throw const FormatException('Invalid restore transaction directory');
      }
      final file = _childFile(_childDirectory(root, name), 'journal.json');
      if (await _type(file) == FileSystemEntityType.notFound) continue;
      if (found != null) throw StateError('Multiple restore transactions');
      final journal = await _read(root, name);
      found = RestoreJournalInspection(
        phase: journal.phase,
        sections: journal.sections,
        updatedAt: (await file.lastModified()).toUtc(),
      );
    }
    return found;
  }

  /// 仅用可信 support 与合法 ID 派生路径，供 worker 重开同一事务。
  static Future<RestoreJournal> open(Directory support, String id) {
    if (!_validId(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid restore transaction ID');
    }
    return _serialize(() async {
      final root = await _resolveRoot(support, create: false);
      if (root == null) {
        throw const FileSystemException('Restore journal root is missing');
      }
      return _withRootLock(root, () async {
        final journal = await _scanRoot(root);
        if (journal == null || journal.id != id) {
          throw const FileSystemException('Restore transaction is missing');
        }
        return journal;
      });
    });
  }

  Future<void> decide(RestoreJournalPhase terminal) {
    if (terminal == RestoreJournalPhase.publishing) {
      throw ArgumentError.value(terminal, 'terminal', 'A terminal phase is required');
    }
    return _serialize(() => _withRootLock(_root, () async {
      if (_requestedDecision != null && _requestedDecision != terminal) {
        throw StateError('Restore decision cannot change direction');
      }
      await _refresh();
      if (_phase != RestoreJournalPhase.publishing) {
        if (_phase != terminal) {
          throw StateError('Restore transaction already has another decision');
        }
        return;
      }
      // 写入失败的同一句柄也只允许沿原方向重试。
      _requestedDecision = terminal;
      await _write(terminal);
      _phase = terminal;
    }));
  }

  /// 已决事务只清理；journal 最后删除，清理失败时下次仍能读到决议。
  Future<void> cleanup() => _serialize(() => _withRootLock(_root, () async {
    final workspaceType = await _type(workspace);
    if (workspaceType == FileSystemEntityType.notFound) {
      if (_phase == RestoreJournalPhase.publishing) {
        throw const FileSystemException('Unresolved restore workspace is missing');
      }
      return;
    }
    await _requireDirectory(workspace);
    final journalType = await _type(_journal);
    if (journalType == FileSystemEntityType.notFound) {
      // journal 已删而空目录删除失败的同向重试。
      if (_phase == RestoreJournalPhase.publishing ||
          !(await workspace.list(followLinks: false).isEmpty)) {
        throw const FormatException('Restore journal is missing');
      }
      await workspace.delete();
      return;
    }
    await _refresh();
    if (_phase == RestoreJournalPhase.publishing) {
      throw StateError('An unresolved restore transaction cannot be cleaned');
    }
    await for (final entity in workspace.list(followLinks: false)) {
      if (_leaf(entity) != 'journal.json') await _deleteTree(entity);
    }
    // 删除失败或出现新条目时保留决议，禁止递归删除整个 workspace。
    await for (final entity in workspace.list(followLinks: false)) {
      if (_leaf(entity) != 'journal.json') {
        throw const FileSystemException('Restore cleanup is incomplete');
      }
    }
    await _journal.delete();
    await workspace.delete();
  }));

  Future<void> _refresh() async {
    await _requireDirectory(workspace);
    final persisted = await _read(_root, id);
    if (persisted.sections.length != sections.length ||
        !persisted.sections.containsAll(sections)) {
      throw const FormatException('Restore sections changed');
    }
    if (_phase != RestoreJournalPhase.publishing && persisted.phase != _phase) {
      throw const FormatException('Restore decision changed');
    }
    _phase = persisted.phase;
  }

  Future<void> _write(RestoreJournalPhase next) async {
    await _requireDirectory(workspace);
    final temporary = _childFile(workspace, 'journal-${_newId()}.tmp');
    await temporary.create(exclusive: true);
    final output = await temporary.open(mode: FileMode.write);
    try {
      await output.writeFrom(utf8.encode(jsonEncode({
        'format': _format,
        'version': _version,
        'transactionId': id,
        'phase': next.name,
        'selectedSections': [
          for (final section in BackupSection.values)
            if (sections.contains(section)) section.name,
        ],
      })));
      await output.flush();
    } finally {
      await output.close();
    }
    final existing = await _type(_journal);
    if (existing != FileSystemEntityType.notFound &&
        existing != FileSystemEntityType.file) {
      throw const FormatException('Invalid restore journal entity');
    }
    // 同目录 rename 替换旧文件；绝不先删除旧 journal。
    await temporary.rename(_journal.path);
  }

  static Future<RestoreJournal?> _scanRoot(Directory root) async {
    await _requireDirectory(root);
    final records = <RestoreJournal>[];
    final unpublished = <Directory>[];
    await for (final entity in root.list(followLinks: false)) {
      final name = _leaf(entity);
      if (name == '.lock') {
        if (await _type(entity) != FileSystemEntityType.file) {
          throw const FormatException('Invalid restore lock');
        }
        continue;
      }
      if (!_validId(name) || await _type(entity) != FileSystemEntityType.directory) {
        throw const FormatException('Invalid restore transaction directory');
      }
      final workspace = _childDirectory(root, name);
      final journal = _childFile(workspace, 'journal.json');
      if (await _type(journal) == FileSystemEntityType.notFound) {
        await _checkUnpublished(workspace);
        unpublished.add(workspace);
      } else {
        records.add(await _read(root, name));
      }
    }
    if (records.length > 1) {
      throw StateError('Multiple restore transactions');
    }
    // 全量校验成功后才回收已确认从未交给发布者的目录。
    for (final workspace in unpublished) {
      await _deleteTree(workspace);
    }
    return records.firstOrNull;
  }

  static Future<RestoreJournal> _read(Directory root, String id) async {
    final file = _childFile(_childDirectory(root, id), 'journal.json');
    if (await _type(file) != FileSystemEntityType.file) {
      throw const FormatException('Invalid restore journal entity');
    }
    final input = await file.open();
    late List<int> bytes;
    try {
      final length = await input.length();
      if (length == 0 || length > _maxBytes) {
        throw const FormatException('Invalid restore journal size');
      }
      bytes = <int>[];
      while (bytes.length < length) {
        final chunk = await input.read(length - bytes.length);
        if (chunk.isEmpty) {
          throw const FormatException('Truncated restore journal');
        }
        bytes.addAll(chunk);
      }
      if (await input.length() != length) {
        throw const FormatException('Restore journal changed while reading');
      }
    } finally {
      await input.close();
    }
    final object = strictObject(
      decodeStrictJson(bytes, maxBytes: _maxBytes, maxDepth: 3),
      const {'format', 'version', 'transactionId', 'phase', 'selectedSections'},
    );
    if (object['format'] != _format ||
        object['version'] is! int || object['version'] != _version ||
        object['transactionId'] != id || !_validId(id)) {
      throw const FormatException('Unsupported or mismatched restore journal');
    }
    final phase = RestoreJournalPhase.values.where(
      (value) => value.name == object['phase'],
    ).firstOrNull;
    final names = object['selectedSections'];
    if (phase == null || names is! List || names.isEmpty ||
        names.length > BackupSection.values.length) {
      throw const FormatException('Invalid restore journal state');
    }
    final sections = <BackupSection>{};
    for (final name in names) {
      final section = BackupSection.values.where(
        (value) => value.name == name,
      ).firstOrNull;
      if (name is! String || section == null || !sections.add(section)) {
        throw const FormatException('Invalid or duplicate restore section');
      }
    }
    final journal = RestoreJournal._(
      root, id, Set<BackupSection>.unmodifiable(sections), phase,
    );
    for (final directory in [journal.stage, journal.rollback]) {
      final type = await _type(directory);
      if (type != FileSystemEntityType.directory &&
          !(phase != RestoreJournalPhase.publishing &&
              type == FileSystemEntityType.notFound)) {
        throw const FormatException('Invalid restore staging or rollback root');
      }
    }
    return journal;
  }

  static Future<void> _checkUnpublished(Directory workspace) async {
    await for (final entity in workspace.list(followLinks: false)) {
      final name = _leaf(entity);
      final type = await _type(entity);
      if ((name == 'stage' || name == 'rollback') &&
          type == FileSystemEntityType.directory &&
          await Directory(entity.path).list(followLinks: false).isEmpty) {
        continue;
      }
      if (_temporaryPattern.hasMatch(name) && type == FileSystemEntityType.file) {
        continue;
      }
      // 无记录却留有发布/回滚数据，不能当成初始化残留抹掉。
      throw const FormatException('Restore journal is missing beside recovery data');
    }
  }

  static Future<Directory?> _resolveRoot(
    Directory support, {required bool create,}
  ) async {
    final supportType = await _type(support);
    if (supportType == FileSystemEntityType.notFound) {
      if (!create) return null;
      await support.create(recursive: true);
    }
    await _requireDirectory(support);
    final canonical = Directory(await support.resolveSymbolicLinks());
    final root = _childDirectory(canonical, _directoryName);
    final rootType = await _type(root);
    if (rootType == FileSystemEntityType.notFound) {
      if (!create) return null;
      await root.create();
    }
    await _requireDirectory(root);
    return root;
  }

  static Future<T> _withRootLock<T>(
    Directory root, Future<T> Function() action,
  ) async {
    await _requireDirectory(root.parent);
    await _requireDirectory(root);
    final lock = _childFile(root, '.lock');
    final type = await _type(lock);
    if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file) {
      throw const FormatException('Invalid restore lock entity');
    }
    final handle = await lock.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.blockingExclusive);
      try {
        return await action();
      } finally {
        await handle.unlock();
      }
    } finally {
      await handle.close();
    }
  }

  static Future<void> _requireDirectory(Directory directory) async {
    if (await _type(directory) != FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid restore directory');
    }
  }

  static Future<void> _deleteTree(FileSystemEntity entity) async {
    final type = await _type(entity);
    if (type == FileSystemEntityType.directory) {
      final directory = Directory(entity.path);
      await for (final child in directory.list(followLinks: false)) {
        await _deleteTree(child);
      }
      await directory.delete();
    } else if (type == FileSystemEntityType.file) {
      await File(entity.path).delete();
    } else if (type == FileSystemEntityType.link) {
      await Link(entity.path).delete();
    } else if (type != FileSystemEntityType.notFound) {
      throw const FileSystemException('Invalid restore cleanup entity');
    }
  }

  static Future<FileSystemEntityType> _type(FileSystemEntity entity) =>
      FileSystemEntity.type(entity.path, followLinks: false);

  static Directory _childDirectory(Directory parent, String name) =>
      Directory.fromUri(parent.uri.resolve('$name/'));

  static File _childFile(Directory parent, String name) =>
      File.fromUri(parent.uri.resolve(name));

  static String _leaf(FileSystemEntity entity) =>
      entity.uri.pathSegments.where((part) => part.isNotEmpty).last;

  static bool _validId(String value) =>
      value.length == 32 && _idPattern.hasMatch(value);

  static String _newId() => List.generate(
    16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

// 协调资源包有界文档读写、只读预览与原子追加，沿用唯一平台保存通道。
import 'dart:io';

import 'package:nyx/core/platform/android_local_document_adapter.dart';
import 'package:nyx/core/platform/local_document_port.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/repositories/resource_backup_service.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'resource_bundle_identity.dart';
import 'resource_bundle_mapper.dart';
import 'resource_catalog_append.dart';

final class LocalResourceBackupService implements ResourceBackupService {
  LocalResourceBackupService(
    this.repository, {
    LocalDocumentPort documents = const AndroidLocalDocumentAdapter(),
    PickLocalFile? pick,
    SaveLocalDocument? save,
    this._cacheDirectory = getTemporaryDirectory,
  }) : pick = pick ?? documents.pickFile,
       save = save ?? documents.saveDocument,
       _privateDocuments = save == null
           ? switch (documents) {
               final LocalPrivateDocumentPort privateDocuments =>
                 privateDocuments,
               _ => null,
             }
           : null;
  final ResourceCatalogRepository repository;
  final PickLocalFile pick;
  final SaveLocalDocument save;
  final LocalPrivateDocumentPort? _privateDocuments;
  final Future<Directory> Function() _cacheDirectory;
  @override
  Future<void> exportBackup() async {
    final snapshot = await repository.load();
    if (ResourceKind.values.every((kind) => snapshot.resources(kind).isEmpty)) {
      throw const ResourceBackupException(ResourceBackupIssue.empty);
    }
    final bytes = ResourceBundleMapper.encode(snapshot);
    final privateDocuments = _privateDocuments;
    if (privateDocuments == null) {
      await save(
        suggestedName: 'nyx-resource-catalog.json',
        mimeType: 'application/json',
        bytes: bytes,
      );
      return;
    }
    if (bytes.length > maxLocalPrivateJsonBytes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    Directory? workspace;
    LocalDocumentSaveResult? outcome;
    try {
      final cache = await _cacheDirectory();
      if (await FileSystemEntity.type(cache.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const FileSystemException('Invalid resource export cache');
      }
      final root = Directory(await cache.resolveSymbolicLinks());
      workspace = await root.createTemp('nyx-resource-export-');
      final source = File.fromUri(
        workspace.uri.resolve('resource-catalog.json'),
      );
      await source.create(exclusive: true);
      await source.writeAsBytes(bytes, flush: true);
      outcome = await privateDocuments.savePrivateDocument(
        sourcePath: source.path,
        suggestedName: 'nyx-resource-catalog.json',
        mimeType: 'application/json',
      );
    } on FileSystemException {
      throw const ResourceBackupException(ResourceBackupIssue.save);
    } finally {
      if (workspace != null) {
        try {
          await workspace.delete(recursive: true);
        } on FileSystemException {
          // 系统保存异常优先，保留目标核对提示；正常返回后清理失败必须显式反馈。
          if (outcome != null) {
            throw ResourceBackupException(
              ResourceBackupIssue.cleanup,
              exportSaved: outcome == LocalDocumentSaveResult.saved,
            );
          }
        }
      }
    }
  }

  @override
  Future<ResourceBackupPreview?> pickRestore() async {
    final file = await pick(
      extensions: const ['json'],
      maxBytes: ResourceBundleMapper.maxBytes,
    );
    if (file == null) return null;
    final current = await repository.load();
    final incoming = ResourceBundleMapper.decode(file.bytes);
    final drafts = freshBundleDrafts(incoming, current);
    if (drafts.isEmpty) {
      throw const ResourceBackupException(ResourceBackupIssue.empty);
    }
    prepareCatalogAppend(current, drafts, expectedRevision: current.revision);
    return ResourceBackupPreview(
      expectedRevision: current.revision,
      resources: drafts,
    );
  }

  @override
  Future<void> append(ResourceBackupPreview preview) async {
    await repository.append(
      preview.resources,
      expectedRevision: preview.expectedRevision,
    );
  }
}

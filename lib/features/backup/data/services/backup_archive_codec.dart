// 在后台以文件流写入标准 ZIP，并按清单流式解压、校验长度、CRC 与 SHA-256。
import 'dart:io';
// The raw inflate stream below is dart:io's; archive exports the same name.
import 'package:archive/archive_io.dart' hide ZLibDecoder;
import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/core/storage/safe_zip_index.dart';
import '../../domain/backup_failure.dart';
import '../../domain/backup_manifest.dart';
import 'backup_limits.dart';
import 'backup_manifest_codec.dart';

abstract final class BackupArchiveCodec {
  static Future<void> write(Directory snapshot, File output, BackupManifest manifest) async {
    final manifestFile = File('${snapshot.path}/manifest.json');
    await manifestFile.writeAsBytes(BackupManifestCodec.encode(manifest), flush: true);
    final encoder = ZipFileEncoder();
    encoder.create(output.path, level: ZipFileEncoder.STORE);
    try {
      await encoder.addFile(manifestFile, 'manifest.json', ZipFileEncoder.STORE);
      for (final file in manifest.files) {
        await encoder.addFile(File('${snapshot.path}/${file.relativePath}'), file.relativePath, ZipFileEncoder.STORE);
      }
    } finally {
      await encoder.close();
    }
    if (await output.length() > BackupLimits.archiveBytes) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
  }

  static Future<BackupManifest> extract(File archive, Directory staging) async {
    FileZipSource? source;
    try {
      source = FileZipSource(archive);
      if (source.length < 4 ||
          source.read(0, 4).join(',') != '80,75,3,4') {
        throw const BackupFailure(BackupFailureKind.notBackup);
      }
      final index = SafeZipIndex(source, checkPath: (path) {
        // Bound names before retaining the full central-directory index, even
        // when an untrusted archive does not contain a Nyx manifest.
        if (path.length > BackupLimits.pathCharacters ||
            path.split('/').length > BackupLimits.pathDepth) {
          throw const BackupFailure(BackupFailureKind.limitExceeded);
        }
      }, limits: const SafeZipLimits(
        archiveBytes: BackupLimits.archiveBytes, totalBytes: BackupLimits.archiveBytes,
        fileBytes: BackupLimits.fileBytes, entries: BackupLimits.files + 1,
        compressionRatio: BackupLimits.compressionRatio));
      final manifestEntry = index.entries['manifest.json'];
      if (manifestEntry == null || manifestEntry.directory) {
        throw const BackupFailure(BackupFailureKind.notBackup);
      }
      if (manifestEntry.size > BackupLimits.manifestBytes) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      final manifest = BackupManifestCodec.decode(index.readFile('manifest.json')!);
      if (index.entries.length != manifest.files.length + 1) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      for (final file in manifest.files) {
        final entry = index.entries[file.relativePath];
        if (entry == null || entry.directory || entry.size != file.byteCount) {
          throw const BackupFailure(BackupFailureKind.corrupted);
        }
      }
      await staging.create(recursive: true);
      for (final section in manifest.sections) {
        await Directory('${staging.path}/sections/${section.section.name}').create(recursive: true);
      }
      for (final file in manifest.files) {
        final entry = index.entries[file.relativePath]!;
        final output = File('${staging.path}/${file.relativePath}');
        await output.parent.create(recursive: true);
        await _extractEntry(archive, entry, file, output);
      }
      return manifest;
    } on BackupFailure {
      rethrow;
    } on UnsafeZipException catch (error) {
      throw BackupFailure(error.limitExceeded ? BackupFailureKind.limitExceeded : BackupFailureKind.corrupted);
    } on FileSystemException {
      throw const BackupFailure(BackupFailureKind.storage);
    } catch (_) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    } finally {
      source?.close();
    }
  }

  static Future<void> _extractEntry(File archive, SafeZipEntry entry, BackupFileEntry expected, File output) async {
    Stream<List<int>> stream = archive.openRead(entry.offset, entry.offset + entry.compressed);
    if (entry.method == 8) {
      stream = stream.transform(ZLibDecoder(raw: true));
    }
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    var size = 0;
    var crc = 0;
    await writeBackupStream(output, stream.map((chunk) {
      size += chunk.length;
      if (size > entry.size) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      crc = getCrc32(chunk, crc);
      hash.add(chunk);
      return chunk;
    }));
    hash.close();
    if (size != entry.size || crc != entry.crc || digest.value.toString() != expected.sha256) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
  }

  static Future<String> fileHash(File file) async => (await sha256.bind(file.openRead()).single).toString();
}

final class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) { value = data; }
  @override
  void close() {}
}

// 定义角色导入草稿的原文、头像、附带资源、被动素材及独立原生脚本文件。
import 'dart:typed_data';

import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import 'character_card.dart';
import 'character_import_metadata.dart';

final class CharacterImportDraft {
  CharacterImportDraft({
    required this.card,
    required Uint8List sourceDocument,
    Uint8List? portraitBytes,
    this.portraitError,
    this.portraitNeedsNormalization = false,
    this.portraitIsOptional = false,
    this.importerIsCurrent,
    List<CatalogResource> importedResources = const [],
    CharacterImportResources? formatResources,
    this.suggestions,
    Map<String, Uint8List> offlineAssets = const {},
    Map<String, List<int>> nativeScriptFiles = const {},
  }) : sourceDocument = sourceDocument.asUnmodifiableView(),
       portraitBytes = portraitBytes?.asUnmodifiableView(),
       importedResources = List.unmodifiable(importedResources),
       formatResources = formatResources == null
           ? null
           : (
               resources: List.unmodifiable(formatResources.resources),
               issues: formatResources.issues,
             ),
       offlineAssets = Map.unmodifiable({
         for (final asset in offlineAssets.entries)
           asset.key: asset.value.asUnmodifiableView(),
       }),
       nativeScriptFiles = Map.unmodifiable({
         for (final file in nativeScriptFiles.entries)
           file.key: List<int>.unmodifiable(file.value),
       });

  final CharacterCard card;
  final Uint8List sourceDocument;
  final Uint8List? portraitBytes;
  final CharacterImportIssue? portraitError;
  final bool portraitNeedsNormalization;
  final bool portraitIsOptional;
  final bool Function()? importerIsCurrent;
  /// Resources decoded by the owning format plugin from the character document.
  final CharacterImportResources? formatResources;
  final CharacterImportSuggestions? suggestions;
  final List<CatalogResource> importedResources;
  final Map<String, Uint8List> offlineAssets;
  final Map<String, List<int>> nativeScriptFiles;

  CharacterImportDraft withPortrait(Uint8List bytes) =>
      _withPreparedPortrait(bytes);

  CharacterImportDraft withoutPortrait() => _withPreparedPortrait(null);

  CharacterImportDraft withImportLease(bool Function() isCurrent) =>
      CharacterImportDraft(
        card: card,
        sourceDocument: sourceDocument,
        portraitBytes: portraitBytes,
        portraitError: portraitError,
        portraitNeedsNormalization: portraitNeedsNormalization,
        portraitIsOptional: portraitIsOptional,
        offlineAssets: offlineAssets,
        nativeScriptFiles: nativeScriptFiles,
        importerIsCurrent: isCurrent,
        formatResources: formatResources,
        suggestions: suggestions,
        importedResources: importedResources,
      );

  CharacterImportDraft withImportedResources(List<CatalogResource> resources) =>
      CharacterImportDraft(
        card: card,
        sourceDocument: sourceDocument,
        portraitBytes: portraitBytes,
        portraitError: portraitError,
        portraitNeedsNormalization: portraitNeedsNormalization,
        portraitIsOptional: portraitIsOptional,
        offlineAssets: offlineAssets,
        nativeScriptFiles: nativeScriptFiles,
        importerIsCurrent: importerIsCurrent,
        formatResources: formatResources,
        suggestions: suggestions,
        importedResources: resources,
      );

  CharacterImportDraft _withPreparedPortrait(Uint8List? bytes) =>
      CharacterImportDraft(
        card: card,
        sourceDocument: sourceDocument,
        portraitBytes: bytes,
        offlineAssets: offlineAssets,
        nativeScriptFiles: nativeScriptFiles,
        importerIsCurrent: importerIsCurrent,
        formatResources: formatResources,
        suggestions: suggestions,
        importedResources: importedResources,
      );
}

enum CharacterImportIssue {
  unsupported,
  missingCardMetadata,
  invalidCard,
  invalidPortrait,
  fileTooLarge,
  unreadableFile,
}

final class CharacterImportException implements Exception {
  const CharacterImportException(this.issue);

  final CharacterImportIssue issue;
}

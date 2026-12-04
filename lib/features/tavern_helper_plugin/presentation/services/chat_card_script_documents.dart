// 将完整角色、世界书、头像与聊天文档操作转接到 Nyx 仓储及会话持久化。
part of 'chat_card_script_host.dart';

extension ChatCardScriptDocuments on ChatCardScriptHost {
  String get _characterAvatar => '${_session!.character.id}.png';

  Future<Object?> _resourceDocument(
    Map<String, Object?> params,
    String documentId,
    bool Function() current,
  ) async {
    _check(current);
    if (params['op'] == 'downloadStatus') {
      final id = params['id'];
      if (id is! String) throw StateError('invalid');
      return _documentDownloads.status(id, documentId: documentId);
    }
    if (params['op'] == 'openChat') {
      final id = params['id'];
      if (id is! String) throw StateError('invalid');
      final target = _findDocumentChat(id);
      if (target == null) throw StateError('not_found');
      // 回执先送回发起文档，再让切换会话释放它自己的运行时。
      Timer(const Duration(milliseconds: 100), () {
        if (_current() && chat.canManageSession(target.id)) {
          chat.openSession(target.id);
        }
      });
      return {'ok': true};
    }
    return _documentTransfer.dispatch(
      params,
      documentId: documentId,
      isCurrent: current,
      read: (kind, id) => _readResourceDocument(kind, id, current),
      write: (kind, id, value, baseline) => _writeResourceDocument(
        kind,
        id,
        value,
        baseline,
        documentId,
        current,
      ),
    );
  }

  void _checkDocumentAvatar(String id) {
    if (id != _characterAvatar && id != _session!.character.id) {
      throw StateError('not_found');
    }
  }

  Future<TavernDocumentSnapshot> _readResourceDocument(
    String kind,
    String id,
    bool Function() current,
  ) async {
    _check(current);
    switch (kind) {
      case 'character':
        _checkDocumentAvatar(id);
        final repository = characters;
        if (repository is! CharacterDocumentRepository) {
          throw StateError('unavailable');
        }
        final bytes = await (repository as CharacterDocumentRepository)
            .readCardDocument(_session!.character.id);
        _check(current);
        if (bytes == null) throw StateError('not_found');
        final raw = jsonDecode(utf8.decode(bytes));
        if (raw is! Map<String, dynamic>) throw StateError('invalid');
        final data = raw['data'];
        if (data is Map<String, dynamic>) {
          final extensions = Map<String, dynamic>.of(
            data['extensions'] as Map<String, dynamic>? ?? const {},
          );
          final primary = _worldbookReader?.getCharWorldbookNames(
            'current',
          )['primary'];
          if (primary is String) extensions['world'] = primary;
          data['extensions'] = extensions;
        }
        return TavernDocumentSnapshot({
          ...raw,
          'avatar': _characterAvatar,
          'chat': _session.id,
        }, baseline: bytes);
      case 'portrait':
        _checkDocumentAvatar(id);
        final repository = characters;
        if (repository is! CharacterDocumentRepository) {
          throw StateError('unavailable');
        }
        final bytes = await (repository as CharacterDocumentRepository)
            .readCardPortrait(_session!.character.id);
        _check(current);
        if (bytes == null) throw StateError('not_found');
        return TavernDocumentSnapshot(base64Encode(bytes));
      case 'worldbook':
        final reader = await _requireWorldbookReader(current);
        final book = reader.bookAtRevision(id, reader.revisionForName(id));
        final document = ChatCardWorldbookReader.toSillyTavernDocument(
          exportStWorldbookDocument(book),
        );
        return TavernDocumentSnapshot(
          document,
          baseline: (book: book, catalogRevision: reader.catalogRevision),
        );
      case 'chat':
        final session = _findDocumentChat(id);
        if (session == null) throw StateError('not_found');
        if (identical(session, _session)) {
          await _persistCurrent(current);
          _check(current);
        }
        final document = StChatStreamMapper.encode(
          session.snapshot(),
          userName: session.macros.userName,
        );
        return TavernDocumentSnapshot([
          document.header.fields,
          for (final row in document.messages) row.fields,
        ]);
      default:
        throw StateError('invalid');
    }
  }

  List<int> _chatMessageIndices(ChatMessageStream stream) {
    final deleted = <String>{
      if (stream.openingVisibility == ChatMessageVisibility.deleted)
        ?stream.openingMessageId,
      for (final link in stream.turnLinks) ...[
        if (link.state.userVisibility == ChatMessageVisibility.deleted)
          ?link.userMessageId,
        if (link.state.assistantVisibility == ChatMessageVisibility.deleted)
          link.assistantMessageId,
      ],
    };
    return [
      for (final (index, message) in stream.messages.indexed)
        if (!deleted.contains(message.id)) index,
    ];
  }

  ChatSession? _findDocumentChat(String name) {
    final id = name.endsWith('.jsonl')
        ? name.substring(0, name.length - 6)
        : name;
    return chat.sessions
        .where(
          (session) =>
              session.character.id == _session!.character.id &&
              (session.id == id || session.customTitle == id),
        )
        .firstOrNull;
  }

  Future<Map<String, Object?>?> _writeResourceDocument(
    String kind,
    String id,
    Object? value,
    Object? baseline,
    String documentId,
    bool Function() current,
  ) async {
    _check(current);
    if (value is! Map<String, dynamic>) throw StateError('invalid');
    final document = value['document'];
    switch (kind) {
      case 'download':
        return _documentDownloads.start(
          id,
          value,
          documentId: documentId,
          isCurrent: () => _current(),
        );
      case 'character':
        _checkDocumentAvatar(id);
        final repository = characters;
        if (repository is! CharacterDocumentRepository ||
            baseline is! Uint8List ||
            document is! Map<String, dynamic>) {
          throw StateError('invalid');
        }
        final portrait = value['portrait'];
        try {
          final updated = await chat.updateSessionCharacterSnapshot((
            isCurrent,
          ) async {
            final saved = await (repository as CharacterDocumentRepository)
                .replaceCardDocument(
                  _session!.character.id,
                  Uint8List.fromList(utf8.encode(jsonEncode(document))),
                  expected: baseline,
                  portrait: portrait is String ? base64Decode(portrait) : null,
                  isCurrent: isCurrent,
                );
            return saved.card;
          }, isCurrent: () => _current(current));
          if (!updated) throw StateError('save_failed');
        } on CharacterSaveException catch (error) {
          throw StateError(switch (error.issue) {
            CharacterSaveIssue.conflict => 'conflict',
            CharacterSaveIssue.invalidDraft => 'invalid',
            CharacterSaveIssue.readOnly => 'denied',
            CharacterSaveIssue.unavailable => 'unavailable',
          });
        }
      case 'worldbook':
        if (document is! Map<String, dynamic> ||
            baseline is! ({Worldbook book, int catalogRevision})) {
          throw StateError('invalid');
        }
        final repository = chat.resources;
        if (repository == null) throw StateError('unavailable');
        final before = baseline.book;
        final reader = await _requireWorldbookReader(current);
        final live = reader.bookAtRevision(id, reader.revisionForName(id));
        if (live != before) throw StateError('conflict');
        final imported = importStWorldbook(
          utf8.encode(jsonEncode(document)),
          name: before.name,
          id: before.id,
        );
        final bySource = {
          for (final entry in before.entries)
            if (entry.compatibility.sourceKey != null)
              entry.compatibility.sourceKey!: entry.id,
        };
        final next = Worldbook(
          id: before.id,
          name: before.name,
          revision: before.revision,
          source: imported.source,
          entries: [
            for (final entry in imported.entries)
              entry.copyWith(
                id: bySource[entry.compatibility.sourceKey] ?? entry.id,
              ),
          ],
        );
        _worldbookUpdatesInFlight++;
        final observed = _worldbookChangeCount;
        var published = false;
        try {
          final catalog = await repository.updateGuarded(
            next,
            expectedRevision: baseline.catalogRevision,
            checkCurrent: () => _check(current),
          );
          published = true;
          final saved = catalog.worldbooks
              .where((book) => book.id == before.id)
              .single;
          reader.replaceCachedBook(
            id,
            saved,
            catalogRevision: catalog.revision,
          );
          unawaited(
            dispatchHostEvent('worldinfo_updated', [
              id,
              document,
            ]).then<void>((_) {}, onError: (Object _) {}),
          );
        } finally {
          await Future<void>(() {});
          _worldbookUpdatesInFlight--;
          if (_worldbookChangeCount - observed > (published ? 1 : 0)) {
            _invalidateWorldbooks(force: true);
          }
        }
      case 'chat':
        if (document is! List ||
            document.length < 2 ||
            document.any((row) => row is! Map<String, Object?>)) {
          throw StateError('invalid');
        }
        if (_findDocumentChat(id) != null) throw StateError('conflict');
        final rows = document.cast<Map<String, Object?>>();
        final source = StChatDocument(
          header: StChatHeader.fromJson(rows.first),
          messages: [
            for (final row in rows.skip(1)) StChatMessage.fromJson(row),
          ],
        );
        final now = DateTime.now().toUtc();
        final stream = StChatStreamMapper.decode(
          source,
          character: _session!.character,
          now: now,
        );
        final projection = StChatSnapshotAdapter.project(
          source,
          stream,
          character: _session.character,
          now: now,
        ).snapshot;
        final snapshot = ChatSessionSnapshot(
          id: projection.id,
          character: projection.character,
          opening: projection.opening,
          createdAt: now,
          updatedAt: now,
          revision: 1,
          turns: projection.turns,
          messageStream: projection.messageStream,
          customTitle: id,
          resources: _session.resources,
          worldbookSettings: _session.worldbookSettings,
          modelTarget: _session.modelTarget,
          personaId: _session.personaId,
          appearanceOverrides: _session.appearanceOverrides,
        );
        if (!await chat.saveDetachedSession(snapshot, isCurrent: current)) {
          throw StateError('save_failed');
        }
      default:
        throw StateError('invalid');
    }
    return null;
  }
}

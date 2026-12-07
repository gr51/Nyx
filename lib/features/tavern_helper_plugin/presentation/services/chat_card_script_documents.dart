// 将完整角色、世界书、头像与聊天文档操作转接到 Nyx 仓储及会话持久化。
part of 'chat_card_script_host.dart';

extension ChatCardScriptDocuments on ChatCardScriptHost {
  String get _characterAvatar => '${_session!.promptCharacter.id}.png';

  Map<String, Object?> get _currentCharacterData {
    final session = _session!;
    final character = session.promptCharacter;
    final effective = session.macros.values;
    return {
      ...TavernResourceDtoMapper.character(character),
      'description': effective[MacroValue.description]!,
      'personality': effective[MacroValue.personality]!,
      'scenario': effective[MacroValue.scenario]!,
    };
  }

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
    if (id != _characterAvatar && id != _session!.promptCharacter.id) {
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
      case 'file':
        final api = _nyx;
        if (api == null) throw StateError('unavailable');
        final file = await api.files.read(
          ChatCardScriptManagement._filePath(id),
        );
        _check(current);
        if (file == null) return const TavernDocumentSnapshot(null);
        final bytes = file['bytes'];
        if (bytes is! List<int>) throw StateError('invalid');
        return TavernDocumentSnapshot({
          'path': file['path'],
          'mimeType': file['mimeType'],
          'base64': base64Encode(bytes),
        });
      case 'character':
        _checkDocumentAvatar(id);
        final repository = characters;
        if (repository is! CharacterDocumentRepository) {
          throw StateError('unavailable');
        }
        final session = _session!;
        final character = session.promptCharacter;
        final projectedCharacter = _currentCharacterData;
        final overrides = session.characterOverrides;
        final bytes = await (repository as CharacterDocumentRepository)
            .readCardDocument(character.id);
        _check(current);
        final live = session.promptCharacter;
        if (live.id != character.id ||
            live.description != character.description ||
            live.personality != character.personality ||
            live.scenario != character.scenario ||
            session.characterOverrides != overrides) {
          throw StateError('stale');
        }
        if (bytes == null) throw StateError('not_found');
        final raw = jsonDecode(utf8.decode(bytes));
        if (raw is! Map<String, dynamic>) throw StateError('invalid');
        final data = raw['data'];
        // V1 根字段与 V2 data 使用同一会话投影，保留两种读取路径的一致性。
        final fields = {
          for (final key in ['description', 'personality', 'scenario'])
            key: projectedCharacter[key],
        };
        raw.addAll(fields);
        if (data is Map<String, dynamic>) data.addAll(fields);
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
        final projected = <String, dynamic>{
          ...raw,
          'avatar': _characterAvatar,
          'chat': session.id,
        };
        return TavernDocumentSnapshot(
          projected,
          baseline: (
            document: jsonDecode(jsonEncode(projected)) as Map<String, dynamic>,
            overrides: overrides,
            characterId: character.id,
          ),
        );
      case 'portrait':
        _checkDocumentAvatar(id);
        final repository = characters;
        if (repository is! CharacterDocumentRepository) {
          throw StateError('unavailable');
        }
        final characterId = _session!.promptCharacter.id;
        final bytes = await (repository as CharacterDocumentRepository)
            .readCardPortrait(characterId);
        _check(current);
        if (_session.promptCharacter.id != characterId) {
          throw StateError('stale');
        }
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
      case 'file':
        return (await _dispatchManagement('file.write', {
          'path': id,
          'base64': value['base64'],
          'mimeType': value['mimeType'] ?? 'application/octet-stream',
        }, current)) as Map<String, Object?>;
      case 'download':
        return _documentDownloads.start(
          id,
          value,
          documentId: documentId,
          isCurrent: () => _current(),
        );
      case 'character':
        _checkDocumentAvatar(id);
        if (baseline
                is! ({
                  Map<String, dynamic> document,
                  ChatCharacterOverrides overrides,
                  String characterId,
                }) ||
            document is! Map<String, dynamic> ||
            value['portrait'] != null) {
          throw StateError('invalid');
        }
        final token = _token;
        final session = _session!;
        if (token == null ||
            session.characterOverrides != baseline.overrides ||
            session.promptCharacter.id != baseline.characterId) {
          throw StateError('conflict');
        }
        if (baseline.characterId != session.character.id) {
          throw StateError('unsupported');
        }
        final before = baseline.document;
        Map<String, dynamic> structural(Map<String, dynamic> value) {
          final copy = jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
          for (final key in ['description', 'personality', 'scenario']) {
            copy.remove(key);
            if (copy['data'] is Map<String, dynamic>) {
              (copy['data'] as Map<String, dynamic>).remove(key);
            }
          }
          return copy;
        }
        if (jsonEncode(ChatCardScriptHost._canonical(structural(document))) !=
            jsonEncode(ChatCardScriptHost._canonical(structural(before)))) {
          throw StateError('invalid');
        }
        String field(String key) {
          final oldData = before['data'];
          final nextData = document['data'];
          final oldValue = oldData is Map<String, dynamic>
              ? oldData[key]
              : before[key];
          final nested = nextData is Map<String, dynamic>
              ? nextData[key]
              : document[key];
          final rootChanged = document[key] != before[key];
          final nestedChanged = nested != oldValue;
          if (rootChanged && nestedChanged && document[key] != nested) {
            throw StateError('invalid');
          }
          final result = rootChanged ? document[key] : nested;
          if (result is! String) throw StateError('invalid');
          return result;
        }
        String? override(String key, String? original) {
          final fields = before['data'] is Map<String, dynamic>
              ? before['data'] as Map<String, dynamic>
              : before;
          final result = field(key);
          return result == fields[key] ? original : result;
        }
        final next = ChatCharacterOverrides(
          description: override('description', baseline.overrides.description),
          personality: override('personality', baseline.overrides.personality),
          scenario: override('scenario', baseline.overrides.scenario),
        );
        if (!next.isValid) throw StateError('invalid');
        if (next != session.characterOverrides) {
          await chat.commitCardCharacterOverrides(
            token,
            next,
            expectedRevision: session.revision,
            isCurrent: () =>
                _current(current) &&
                session.promptCharacter.id == baseline.characterId &&
                session.characterOverrides == baseline.overrides,
          );
        }
      case 'worldbook':
        if (document is! Map<String, dynamic> ||
            baseline is! ({Worldbook book, int catalogRevision})) {
          throw StateError('invalid');
        }
        final repository = _publicSessionResourceOwner;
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
        final token = _token;
        final confirm = confirmWorldbookReplace;
        if (token == null || confirm == null) throw StateError('unavailable');
        final selection = _session!.resources;
        final sessionRevision = _session.revision;
        final observed = _worldbookChangeCount;
        bool scopeCurrent() => current() && _session.resources == selection;
        final patch = ChatCardWorldbookPatch(
          repository: repository,
          approvedCatalogBookIds: _approvedCatalogBookIds,
          currentContextIdentity: () => _token,
          currentSelection: () => _session.resources,
          isCurrent: () => _current(),
        );
        final edit = await patch.prepareDocument(
          contextIdentity: token,
          selection: selection,
          baseline: before,
          draft: next,
          expectedCatalogRevision: baseline.catalogRevision,
          requestCurrent: scopeCurrent,
        );
        final accepted = await confirm(
          edit,
          isCurrent: scopeCurrent,
          revoked: _interactionLifetime.future,
        );
        final approval = patch.approve(edit, confirmedSharedMutation: accepted);
        _worldbookUpdatesInFlight++;
        _worldbookBindingInFlight = true;
        try {
          await patch.commit(
            edit,
            approval: approval,
            publishSession: (value, checkCurrent) => _publishResourceSelection(
              value,
              expectedRevision: sessionRevision,
              checkCurrent: checkCurrent,
            ),
          );
          _check(current);
          await _reloadManagedWorldbookReader(current);
          unawaited(
            dispatchHostEvent('worldinfo_updated', [
              id,
              document,
            ]).then<void>((_) {}, onError: (Object _) {}),
          );
        } finally {
          _worldbookBindingInFlight = false;
          _worldbookUpdatesInFlight--;
          if (_worldbookChangeCount != observed) {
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

// 管理当前会话的世界书正文、隐藏与绑定，以单次会话 CAS 持久化，不改共享目录。
part of 'chat_card_script_host.dart';

extension _CardWorldbookManagement on ChatCardScriptHost {
  Future<Object?> _manageWorldbook(
    String method,
    Map<String, Object?> params,
    bool Function() requestCurrent,
    Future<void> revoked, {
    void Function()? didPublish,
  }) async {
    TavernProtocol.keys(params, const {'name', 'entries', 'chat'});
    final session = _session;
    final token = _token;
    final repository = _publicSessionResourceOwner;
    final confirm = confirmWorldbookReplace;
    if (session == null || token == null || confirm == null) {
      throw StateError('unavailable');
    }
    final binds =
        method == 'worldbook.rebind' || method == 'worldbook.getOrCreate';
    if (binds && params['chat'] != 'current') throw StateError('unavailable');
    if (!binds && params.containsKey('chat')) throw StateError('invalid');
    final rawName = params['name'];
    if (rawName != null &&
        (rawName is! String || !ChatCardWorldbookReader.isValidName(rawName))) {
      throw StateError('invalid');
    }
    if (method != 'worldbook.getOrCreate' &&
        rawName == null &&
        method != 'worldbook.rebind') {
      throw StateError('invalid');
    }
    final rawEntries = params['entries'] ?? const <Object?>[];
    if (rawEntries is! List ||
        (binds || method == 'worldbook.delete') && rawEntries.isNotEmpty) {
      throw StateError('invalid');
    }
    // Freeze the complete supplied draft before any asynchronous confirmation.
    final entries = ChatCardWorldbookPatch.freezeSparse(rawEntries);
    try {
      return await _serializeWrite<Object?>(
        session,
        (currentRequest) async {
          final selection = session.resources;
          final sessionRevision = session.revision;
          bool current() => currentRequest() && session.resources == selection;
          _check(current);
          final existingReader = await _requireWorldbookReader(current);
          if (method == 'worldbook.getOrCreate') {
            final bound = existingReader.getChatWorldbookName('current');
            if (bound != null) return {'name': bound};
          }
          final catalog = selection.effectiveCatalog(await repository.read());
          _check(current);
          final name = rawName as String? ?? '聊天世界书 ${newOpaqueId()}';
          final matches = catalog.worldbooks
              .where((book) => book.name == name)
              .toList();
          if (matches.length > 1) throw StateError('conflict');
          final original = matches.singleOrNull;
          if (method == 'worldbook.create' && original != null) {
            return {'created': false};
          }
          if (method == 'worldbook.delete' && original == null) {
            return {'deleted': false};
          }
          if (method == 'worldbook.rebind' &&
              original == null &&
              rawName != null) {
            throw StateError('unavailable');
          }
          final action = switch (method) {
            'worldbook.delete' => ChatCardWorldbookAction.delete,
            'worldbook.rebind' => ChatCardWorldbookAction.rebind,
            'worldbook.getOrCreate' =>
              original == null
                  ? ChatCardWorldbookAction.createAndBind
                  : ChatCardWorldbookAction.rebind,
            'worldbook.create' || 'worldbook.upsert' =>
              original == null
                  ? ChatCardWorldbookAction.create
                  : ChatCardWorldbookAction.update,
            _ => throw StateError('unavailable'),
          };
          final nextSelection = method == 'worldbook.rebind'
              ? rawName == null
                    ? selection.withIds(ResourceKind.worldbook, const [])
                    : selection.withIds(ResourceKind.worldbook, [original!.id])
              : binds && original != null
              ? selection.withIds(ResourceKind.worldbook, [original.id])
              : null;
          final patch = ChatCardWorldbookPatch(
            repository: repository,
            currentContextIdentity: () => _token,
            currentSelection: () => session.resources,
            isCurrent: () => _current(),
            publishGuarded:
                ({
                  required expectedCatalogRevision,
                  required checkCurrent,
                  required update,
                }) {
                  if (expectedCatalogRevision != catalog.revision) {
                    throw const ResourceCatalogException(
                      ResourceCatalogIssue.conflict,
                    );
                  }
                  checkCurrent();
                  return update();
                },
          );
          final edit = await patch.prepareManagement(
            contextIdentity: token,
            selection: selection,
            baseline: catalog,
            action: action,
            name: name,
            original: original,
            entries: entries,
            requestCurrent: current,
            nextSelection: nextSelection,
          );
          final accepted = await confirm(
            edit,
            isCurrent: current,
            revoked: revoked,
          );
          final approval = patch.approve(
            edit,
            confirmedSharedMutation: accepted,
          );
          final notices = _worldbookChangeCount;
          _worldbookUpdatesInFlight++;
          _worldbookBindingInFlight = true;
          try {
            final result = await patch.commit(
              edit,
              approval: approval,
              publishSession: (value, checkCurrent) =>
                  _publishResourceSelection(
                    value,
                    expectedRevision: sessionRevision,
                    checkCurrent: checkCurrent,
                  ),
            );
            didPublish?.call();
            if (action == ChatCardWorldbookAction.delete) {
              _approvedCatalogBookIds.remove(original!.id);
            } else if (edit.resultBook != null) {
              _approvedCatalogBookIds.add(edit.resultBook!.id);
            }
            _check(currentRequest);
            await _reloadManagedWorldbookReader(currentRequest);
            if (_worldbookReader?.catalogRevision != result.revision) {
              throw StateError('conflict');
            }
            final response = switch (method) {
              'worldbook.create' || 'worldbook.upsert' => <String, Object?>{
                'created': original == null,
              },
              'worldbook.delete' => <String, Object?>{'deleted': true},
              'worldbook.rebind' => <String, Object?>{},
              'worldbook.getOrCreate' => <String, Object?>{
                'name': _worldbookReader!.getChatWorldbookName('current'),
              },
              _ => throw StateError('unavailable'),
            };
            return {...response, 'snapshot': _worldbookSnapshot()};
          } finally {
            _worldbookBindingInFlight = false;
            _worldbookUpdatesInFlight--;
            if (_worldbookChangeCount != notices) {
              _invalidateWorldbooks(force: true);
            }
          }
        },
        isCurrent: requestCurrent,
        revoked: revoked,
      );
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    } on ResourceCatalogException catch (failure) {
      throw StateError(switch (failure.issue) {
        ResourceCatalogIssue.conflict => 'conflict',
        ResourceCatalogIssue.invalid => 'invalid',
        ResourceCatalogIssue.tooLarge => 'limit',
        _ => 'unavailable',
      });
    }
  }

  /// 完整资源选择以一次公共会话 CAS 提交，正文、隐藏和绑定共用同一版本。
  Future<void> _publishResourceSelection(
    ChatResourceSelection value, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) async {
    final context = _nyx;
    final session = _session;
    if (context == null || session == null) throw StateError('unavailable');
    final api = context.resources;
    checkCurrent();
    final bodies = value.bodyOverrides;
    // 发布前保留编辑/确认条件；CAS 成功同步修订后，不再把本次选择变化误判为撤销。
    await context.runWithRequestCurrent(
      () {
        if (session.revision == expectedRevision) checkCurrent();
        return true;
      },
      () => api.setSelection({
        'presetMode': value.presetMode.name,
        'presetId': value.presetId,
        'worldbookIds': value.worldbookIds,
        'characterWorldbookId': value.characterWorldbookId,
        'regexRuleIds': value.regexRuleIds,
        'quickPhraseIds': value.quickPhraseIds,
        'hiddenResourceIds': value.hiddenResourceIds,
        'bodyOverrides': bodies == null
            ? null
            : {
                'revision': bodies.revision,
                'presets': [
                  for (final item in bodies.presets)
                    NyxPluginResourceMapper.encode(item),
                ],
                'worldbooks': [
                  for (final item in bodies.worldbooks)
                    NyxPluginResourceMapper.encode(item),
                ],
                'regexRules': [
                  for (final item in bodies.regexRules)
                    NyxPluginResourceMapper.encode(item),
                ],
              },
      }, expectedSessionRevision: expectedRevision),
    );
    // SDK 已复核请求租约；成功提交会改变选择，不能再检查旧选择是否仍相等。
  }

  Future<void> _reloadManagedWorldbookReader(
    bool Function() requestCurrent,
  ) async {
    final session = _session!;
    final selection = session.resources;
    bool scopeCurrent() => _current() && session.resources == selection;
    final reader = await ChatCardWorldbookReader.load(
      repository: _publicSessionResourceOwner,
      selection: selection,
      characterId: session.promptCharacter.id,
      isCurrent: scopeCurrent,
      requestCurrent: requestCurrent,
      approvedCatalogBookIds: _approvedCatalogBookIds,
    );
    _check(requestCurrent);
    if (!scopeCurrent()) throw StateError('stale');
    _worldbookScopeCurrent = scopeCurrent;
    _worldbookReader = reader;
  }
}

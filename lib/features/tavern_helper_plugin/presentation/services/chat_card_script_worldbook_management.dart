// 原生确认的目录管理与真实当前会话世界书绑定；不扩展全局或角色绑定。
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
    final repository = chat.resources;
    final confirm = confirmWorldbookReplace;
    if (session == null ||
        token == null ||
        repository == null ||
        confirm == null) {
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
    if (method != 'worldbook.getOrCreate' && rawName == null) {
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
          final catalog = await repository.read();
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
          if (method == 'worldbook.rebind' && original == null) {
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
          final nextSelection = binds && original != null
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
          var published = false;
          _worldbookUpdatesInFlight++;
          _worldbookBindingInFlight = edit.nextSelection != null;
          try {
            ResourceCatalogSnapshot? catalogPublished;
            void rememberPublication(ResourceCatalogSnapshot snapshot) {
              catalogPublished = snapshot;
              published = true;
              didPublish?.call();
              if (action == ChatCardWorldbookAction.delete) {
                _approvedCatalogBookIds.remove(original!.id);
              } else if (edit.resultBook != null) {
                _approvedCatalogBookIds.add(edit.resultBook!.id);
              }
            }

            late final ResourceCatalogSnapshot result;
            try {
              result = await patch.commit(
                edit,
                approval: approval,
                onCatalogPublished: rememberPublication,
                publishBinding: (value, checkCurrent) async {
                  // Catalog and session publication both invoke this revocable gate
                  // immediately before their existing durable write owner publishes.
                  await chat.commitCardResourceSelection(
                    token,
                    value,
                    expectedRevision: sessionRevision,
                    isCurrent: () {
                      checkCurrent();
                      return current();
                    },
                  );
                },
              );
            } on Object {
              // Never claim a cross-owner rollback. A failed session publication
              // leaves the confirmed catalog creation real and discoverable.
              if (catalogPublished == null ||
                  action != ChatCardWorldbookAction.createAndBind) {
                rethrow;
              }
              if (!_current(currentRequest)) rethrow;
              await _reloadManagedWorldbookReader(currentRequest);
              return {
                'name': edit.after.name,
                'bindingApplied': false,
                'snapshot': _worldbookSnapshot(),
              };
            }
            didPublish?.call();
            if (action == ChatCardWorldbookAction.delete) {
              _approvedCatalogBookIds.remove(original!.id);
            } else if (edit.resultBook != null) {
              // Creation does not bind. The exact confirmed book remains usable
              // within this activation, without exposing the rest of the catalog.
              _approvedCatalogBookIds.add(edit.resultBook!.id);
            }
            if (!_current(currentRequest)) throw StateError('stale');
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
            await Future<void>(() {});
            _worldbookBindingInFlight = false;
            _worldbookUpdatesInFlight--;
            if (_worldbookChangeCount - notices > (published ? 1 : 0)) {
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

  Future<void> _reloadManagedWorldbookReader(
    bool Function() requestCurrent,
  ) async {
    final session = _session!;
    final selection = session.resources;
    bool scopeCurrent() => _current() && session.resources == selection;
    final reader = await ChatCardWorldbookReader.load(
      repository: chat.resources!,
      selection: selection,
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

// 声明消息流的可信上下文、投影重建和 v18 原子持久化窄接口，不实现会话存储。
import '../../models/chat_message_record.dart';
import '../../models/chat_message_stream.dart';
import 'message_api_failure.dart';
import 'message_api_view_source.dart';

final class MessageApiLease {
  MessageApiLease({this._checkCurrent});

  final void Function()? _checkCurrent;
  bool _active = true;

  void check() {
    if (!_active) {
      messageApiFail(MessageApiError.unavailable);
    }
    _checkCurrent?.call();
  }

  void cancel() {
    _active = false;
  }
}

/// Created only by trusted host wiring, never decoded from RPC parameters.
final class MessageApiContext {
  MessageApiContext({
    required this.sessionId,
    required this.epoch,
    required this.frameId,
    required Set<String> capabilities,
    required this.lease,
  }) : capabilities = Set.unmodifiable(capabilities);

  final String sessionId;
  final int epoch;
  final String frameId;
  final Set<String> capabilities;
  final MessageApiLease lease;

  void require(String capability) {
    lease.check();
    if (!capabilities.contains(capability)) {
      messageApiFail(MessageApiError.denied);
    }
  }

  @override
  String toString() => 'MessageApiContext(<redacted>)';
}

final class MessageApiSnapshot {
  const MessageApiSnapshot({
    required this.sessionId,
    required this.epoch,
    required this.revision,
    required this.writeVersion,
    required this.stream,
    required this.viewSource,
    required this.userName,
    required this.assistantName,
  });

  static const requiredWriteVersion = 18;
  final String sessionId;
  final int epoch;
  final int revision;
  /// The document owner promises that writes use v18, including supported migrations.
  final int writeVersion;
  final ChatMessageStream stream;
  /// Null when public extra provenance or the full swipe set is unavailable.
  final MessageApiViewSource? viewSource;
  final String userName;
  final String assistantName;

  void check(MessageApiContext context, int expectedRevision, {bool forWrite = true}) {
    context.lease.check();
    if (sessionId != context.sessionId || epoch != context.epoch ||
        revision != expectedRevision) {
      messageApiFail(MessageApiError.stale);
    }
    if (forWrite && writeVersion != requiredWriteVersion) {
      messageApiFail(MessageApiError.unavailable);
    }
  }

  MessageApiViewSource requireViewSource() =>
      viewSource ?? messageApiFail(MessageApiError.unavailable);

  @override
  String toString() => 'MessageApiSnapshot($revision, <redacted>)';
}

/// Implemented by the document owner. Rebuild opening/turnLinks and reply state
/// from these exact immutable records; preserve message order and all opaque
/// metadata. Never clear links just to make a reordered stream constructible.
/// If a lossless UI projection is unavailable, throw unavailable before commit.
abstract interface class MessageApiProjectionPort {
  ChatMessageStream rebuild({
    required ChatMessageStream before,
    required List<ChatMessageRecord> messages,
  });
}

final class MessageApiOperation {
  const MessageApiOperation({
    required this.context,
    required this.expectedRevision,
    required this.opId,
    required this.digest,
  });

  final MessageApiContext context;
  final int expectedRevision;
  final String opId;
  final String digest;

  @override
  String toString() => 'MessageApiOperation(<redacted>)';
}

enum MessageApiRefresh { none, affected, all }

final class MessageApiCommit {
  const MessageApiCommit({
    required this.operation,
    required this.before,
    required this.after,
    required this.beforeViewSource,
    required this.afterViewSource,
    required this.changed,
    this.refresh = MessageApiRefresh.affected,
  });

  final MessageApiOperation operation;
  final ChatMessageStream before;
  final ChatMessageStream after;
  final MessageApiViewSource beforeViewSource;
  final MessageApiViewSource afterViewSource;
  final bool changed;
  /// Controls UI invalidation only. Every mode publishes the new stream and
  /// confirmed kernel mirror; none must never leave stale session state behind.
  final MessageApiRefresh refresh;
}

final class MessageApiReceipt {
  const MessageApiReceipt({
    required this.sessionId,
    required this.epoch,
    required this.opId,
    required this.digest,
    required this.revision,
    required this.changed,
  });

  final String sessionId;
  final int epoch;
  final String opId;
  final String digest;
  final int revision;
  final bool changed;

  @override
  String toString() => 'MessageApiReceipt($revision, <redacted>)';
}

/// No backing store lives in this feature. Both replay and commit MUST check
/// live grants (chat.read.v1 + chat.write.v1), session+epoch, lease, v18
/// availability and (opId,digest) under the owner's lock. snapshot checks live
/// read grants and scope too. Derive grants from the host, never trust the copy
/// in context as the authoritative grant at the eventual commit point.
/// commit additionally CAS-checks expectedRevision and persists the complete
/// after stream + exact candidate presence/public fallback from afterViewSource
/// + v17 projection + receipt as ONE atomic document transaction. Archive and
/// opaque envelope data stay document-owned, never reconstructed from a wire view.
/// Persist first, publish to UI/mirrors second, then resolve. Failure publishes
/// nothing. changed=false still records the opId, without advancing revision.
/// Replay returns null ONLY for an unseen opId; same opId/different digest is
/// invalid. Receipts survive adapter recreation and are scoped to frame+epoch;
/// cap the ledger at 4096 per epoch and reject overflow, never evict live keys.
abstract interface class MessageApiHostPort {
  Future<MessageApiSnapshot> snapshot(MessageApiContext context);
  Future<MessageApiReceipt?> replay(MessageApiOperation operation);
  Future<MessageApiReceipt> commit(MessageApiCommit change);
}

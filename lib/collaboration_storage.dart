import 'package:flutter/services.dart';

import 'collaboration.dart';

/// A queue acknowledgment must only remove the exact confirmed operation.
abstract interface class CollaborationCasStore {
  Future<bool> replaceSharedDraftIfOperation(
    String account,
    String? expectedOperation,
    SharedDraft draft,
  );
  Future<bool> clearSharedDraftIfOperation(
    String account,
    String group,
    String operation,
  );
}

abstract interface class CollaborationCipher {
  Future<void> ensureKey({required bool hasRecords});
  Future<Uint8List> seal(String scope, Uint8List bytes);
  Future<Uint8List> open(String scope, Uint8List bytes);
}

class AndroidCollaborationCipher implements CollaborationCipher {
  const AndroidCollaborationCipher();

  static const _channel = MethodChannel('br.com.miau.viagens/collab-cipher');

  @override
  Future<void> ensureKey({required bool hasRecords}) =>
      _channel.invokeMethod<void>('ensureKey', hasRecords);

  @override
  Future<Uint8List> seal(String scope, Uint8List bytes) async => (await _channel
      .invokeMethod<Uint8List>('seal', {'scope': scope, 'bytes': bytes}))!;

  @override
  Future<Uint8List> open(String scope, Uint8List bytes) async => (await _channel
      .invokeMethod<Uint8List>('open', {'scope': scope, 'bytes': bytes}))!;
}

const collaborationCipherOverhead = 29;
const collaborationRecordLimit = 256 * 1024;

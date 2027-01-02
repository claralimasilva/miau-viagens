import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'cover_cloud.dart';

/// Cloud limit includes the authenticated envelope. Local export is unchanged.
const cloudBackupFileLimit = 16 * 1024 * 1024;
final _uuid = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
);
final _hex = RegExp(r'^[a-f0-9]{64}$');

bool validCloudBackup(Uint8List bytes) =>
    bytes.length >= 49 &&
    bytes.length <= cloudBackupFileLimit &&
    bytes[0] == 77 &&
    bytes[1] == 86 &&
    bytes[2] == 66 &&
    bytes[3] == 1;

class BackupCloudRecord {
  BackupCloudRecord.fromJson(Map<String, dynamic> json)
    : id = json['generation'] as String,
      digest = json['digest'] as String,
      size = json['bytes'] as int,
      state = json['state'] as String,
      created = DateTime.parse(json['created_at'] as String).toUtc(),
      expires = DateTime.parse(json['expires_at'] as String).toUtc() {
    if (!_uuid.hasMatch(id) ||
        !_hex.hasMatch(digest) ||
        size < 49 ||
        size > cloudBackupFileLimit ||
        !const ['ready', 'pending', 'deleting'].contains(state) ||
        expires.difference(created) != const Duration(days: 7)) {
      throw const FormatException('Resposta do backup inválida.');
    }
  }
  final String id, digest, state;
  final int size;
  final DateTime created, expires;
  bool get ready => state == 'ready' && expires.isAfter(DateTime.now());
}

typedef BackupCloudRequest = Future<Uint8List> Function(
  String owner,
  String session,
  String method, {
  Map<String, String>? query,
  Uint8List? body,
  required int max,
});

class BackupCloud {
  BackupCloud(this._request, this.owner, this.session);
  final BackupCloudRequest _request;
  final String owner, session;
  static bool get configured =>
      const bool.fromEnvironment('MIAU_VIAGENS_BACKUP_CLOUD') &&
      CoverCloud.configured;

  static BackupCloud current() {
    final account = CoverCloud.instance;
    final owner = account.collaborationOwner;
    final session = account.collaborationSessionKey;
    if (!configured || owner == null || session == null) {
      throw const CoverCloudFailure(
        'Entre na Conta Miau em Ajustes para usar o backup na nuvem.',
      );
    }
    return BackupCloud(account.backupRequest, owner, session);
  }

  Map<String, dynamic> _object(Uint8List bytes) =>
      Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);

  Future<List<BackupCloudRecord>> list() async {
    final rows = _object(
      await _request(owner, session, 'GET', max: 65536),
    )['backups'];
    if (rows is! List || rows.length > 3) {
      throw const FormatException('Lista inválida.');
    }
    final result = rows
        .map(
          (row) =>
              BackupCloudRecord.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    if (result.map((r) => r.id).toSet().length != result.length) {
      throw const FormatException('Lista inválida.');
    }
    return result;
  }

  Future<void> upload(Uint8List archive) async {
    if (!validCloudBackup(archive)) {
      throw const FormatException(
        'Arquivo cifrado inválido ou acima de 16 MiB.',
      );
    }
    final hash = sha256.convert(archive).toString();
    final result = _object(
      await _request(
        owner,
        session,
        'PUT',
        query: {'sha256': hash},
        body: archive,
        max: 65536,
      ),
    );
    if (result['sha256'] != hash ||
        result['bytes'] != archive.length ||
        result['id'] is! String ||
        !_uuid.hasMatch(result['id'] as String)) {
      throw const FormatException('Envio não confirmado.');
    }
  }

  Future<Uint8List> download(BackupCloudRecord record) async {
    if (!record.ready) throw const FormatException('Backup indisponível.');
    final bytes = await _request(
      owner,
      session,
      'GET',
      query: {'id': record.id},
      max: cloudBackupFileLimit,
    );
    if (!validCloudBackup(bytes) ||
        bytes.length != record.size ||
        sha256.convert(bytes).toString() != record.digest) {
      throw const FormatException('Integridade do backup inválida.');
    }
    return bytes;
  }

  Future<void> remove(BackupCloudRecord record) async {
    final result = _object(
      await _request(
        owner,
        session,
        'DELETE',
        query: {'id': record.id},
        max: 65536,
      ),
    );
    if (result['removed'] != true || result['id'] != record.id) {
      throw const FormatException('Exclusão não confirmada.');
    }
  }
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/backup_cloud.dart';

void main() {
  const owner = '11111111-1111-4111-8111-111111111111';
  const session = 'fixture-session';
  const id = '22222222-2222-4222-8222-222222222222';
  final archive = Uint8List.fromList([
    77,
    86,
    66,
    1,
    ...List<int>.filled(50, 42),
  ]);
  final digest = sha256.convert(archive).toString();
  Uint8List json(Object value) =>
      Uint8List.fromList(utf8.encode(jsonEncode(value)));
  final created = DateTime.now().toUtc();
  Map<String, Object?> row() => {
    'generation': id,
    'digest': digest,
    'bytes': archive.length,
    'state': 'ready',
    'created_at': created.toIso8601String(),
    'expires_at': created.add(const Duration(days: 7)).toIso8601String(),
  };

  test('cloud limit includes exact envelope; malformed archive refused', () {
    expect(validCloudBackup(archive), isTrue);
    expect(validCloudBackup(Uint8List(49)), isFalse);
    final tooLarge = Uint8List(cloudBackupFileLimit + 1)..setAll(0, archive);
    expect(validCloudBackup(tooLarge), isFalse);
  });

  test('account-scoped byte upload, verified download and exact generation removal', () async {
    var calls = 0;
    final service = BackupCloud(
      (actualOwner, actualSession, method, {query, body, required max}) async {
        expect(actualOwner, owner);
        expect(actualSession, session);
        calls++;
        if (method == 'PUT') {
          expect(query, {'sha256': digest});
          expect(body, archive);
          return json({'id': id, 'sha256': digest, 'bytes': archive.length});
        }
        if (method == 'DELETE') {
          expect(query, {'id': id});
          return json({'removed': true, 'id': id});
        }
        if (query == null) {
          return json({
            'backups': [row()],
          });
        }
        expect(query, {'id': id});
        expect(max, cloudBackupFileLimit);
        return archive;
      },
      owner,
      session,
    );
    await service.upload(archive);
    final rows = await service.list();
    expect(rows.single.digest, digest);
    expect(await service.download(rows.single), archive);
    await service.remove(rows.single);
    expect(calls, 4);
  });

  test('corrupt downloads and wrong acknowledgements fail closed', () async {
    final corrupted = Uint8List.fromList(archive)..[10] = 7;
    final service = BackupCloud(
      (_, _, method, {query, body, required max}) async {
        if (method == 'GET') return corrupted;
        return json({'id': id, 'sha256': 'wrong', 'bytes': archive.length});
      },
      owner,
      session,
    );
    await expectLater(service.upload(archive), throwsFormatException);
    await expectLater(
      service.download(BackupCloudRecord.fromJson(row())),
      throwsFormatException,
    );
  });
}

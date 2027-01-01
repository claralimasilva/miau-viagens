import 'dart:math';
import 'dart:typed_data';

import 'trips.dart';

const documentLimit = 8 * 1024 * 1024;
const vaultLimit = 24 * 1024 * 1024;
const vaultRecordLimit = 32768;
const encryptionOverhead = 29;

enum ReservationKind {
  flight('Voo'),
  lodging('Hospedagem'),
  car('Aluguel de carro'),
  tour('Passeio'),
  ticket('Ingresso'),
  restaurant('Restaurante'),
  insurance('Seguro viagem'),
  passport('Passaporte'),
  visa('Visto'),
  contact('Contato de emergência'),
  other('Outro documento');

  const ReservationKind(this.label);
  final String label;
}

enum ReservationStatus {
  planned('Planejada'),
  confirmed('Confirmada'),
  used('Utilizada'),
  cancelled('Cancelada');

  const ReservationStatus(this.label);
  final String label;
}

String vaultId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

bool validVaultId(String id) => RegExp(r'^[a-f0-9]{32}$').hasMatch(id);

String reservationScope(int tripId, String id) => 'reservation:$tripId:$id';
String attachmentScope(int tripId, String id, String attachmentId) =>
    'attachment:$tripId:$id:$attachmentId';

class Reservation {
  const Reservation({
    required this.id,
    required this.kind,
    required this.title,
    this.status = ReservationStatus.planned,
    this.provider = '',
    this.code = '',
    this.start,
    this.end,
    this.expiry,
    this.contact = '',
    this.notes = '',
  });

  final String id;
  final ReservationKind kind;
  final String title;
  final ReservationStatus status;
  final String provider;
  final String code;
  final String? start;
  final String? end;
  final String? expiry;
  final String contact;
  final String notes;

  String? validate() {
    if (!validVaultId(id) || title.trim().isEmpty || title.length > 120) {
      return 'Informe um título válido de até 120 caracteres.';
    }
    if (provider.length > 200 ||
        code.length > 250 ||
        contact.length > 250 ||
        notes.length > 2000) {
      return 'Revise o tamanho dos campos.';
    }
    for (final date in [start, end, expiry]) {
      if (date != null && parseCivilDate(date) == null) {
        return 'Informe datas válidas.';
      }
    }
    if (start != null && end != null && end!.compareTo(start!) < 0) {
      return 'A data final deve ser igual ou posterior à inicial.';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'title': title,
    'status': status.name,
    'provider': provider,
    'code': code,
    'start': start,
    'end': end,
    'expiry': expiry,
    'contact': contact,
    'notes': notes,
  };

  factory Reservation.fromJson(String id, Map<String, dynamic> json) =>
      Reservation(
        id: id,
        kind: ReservationKind.values.byName(json['kind'] as String),
        title: json['title'] as String,
        status: ReservationStatus.values.byName(json['status'] as String),
        provider: json['provider'] as String,
        code: json['code'] as String,
        start: json['start'] as String?,
        end: json['end'] as String?,
        expiry: json['expiry'] as String?,
        contact: json['contact'] as String,
        notes: json['notes'] as String,
      );
}

String? expiryNotice(Reservation reservation, DateTime today) {
  final expiry = reservation.expiry;
  if (expiry == null) return null;
  final days = daysUntil(expiry, today);
  if (days < 0) return 'Vencido';
  if (days == 0) return 'Vence hoje';
  if (days <= 30) return 'Vence em $days dia(s)';
  return null;
}

class VaultEnvelope {
  const VaultEnvelope(this.id, this.bytes);
  final String id;
  final Uint8List bytes;
}

class VaultAttachment {
  const VaultAttachment(this.id, this.size);
  final String id;
  final int size;
}

abstract interface class ReservationStore {
  Future<List<VaultEnvelope>> listReservations(int tripId);
  Future<void> saveReservation(
    int tripId,
    VaultEnvelope record, {
    required bool editing,
  });
  Future<void> deleteReservation(int tripId, String id);
  Future<List<VaultAttachment>> listAttachments(int tripId, String recordId);
  Future<int> vaultUsage(int tripId);
  Future<void> saveAttachment(
    int tripId,
    String recordId,
    VaultEnvelope attachment,
  );
  Future<Uint8List> readAttachment(
    int tripId,
    String recordId,
    String attachmentId,
  );
  Future<void> deleteAttachment(
    int tripId,
    String recordId,
    String attachmentId,
  );
}

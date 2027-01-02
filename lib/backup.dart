import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'finance.dart';
import 'itinerary.dart';
import 'packing.dart';
import 'trips.dart';

const backupPlainLimit = 16 * 1024 * 1024;
const backupFileLimit = backupPlainLimit + 64;
const backupCoverLimit = 10 * 1024 * 1024;
const backupTripLimit = 100;
const backupRecordLimit = 10000;

Map<String, dynamic> backupMap(Object? value) =>
    Map<String, dynamic>.from(value as Map);
List<Map<String, dynamic>> backupRows(Object? value) =>
    (value as List).map(backupMap).toList();

class BackupSelection {
  const BackupSelection(
    this.tripIds, {
    this.covers = true,
    this.finance = false,
    this.packing = true,
  });
  final List<int> tripIds;
  final bool covers, finance, packing;
}

class BackupTrip {
  const BackupTrip(
    this.trip,
    this.activities,
    this.finance,
    this.allowances,
    this.packing,
  );
  final Trip trip;
  final List<ItineraryActivity> activities;
  final List<Map<String, dynamic>> finance;
  final List<BagAllowance> allowances;
  final List<PackingItem> packing;

  Map<String, Object?> toJson() => {
    'trip': {
      'title': trip.title,
      'destination': trip.destination,
      'country': trip.country,
      'kind': trip.kind.name,
      'status': trip.status.name,
      'start': trip.start,
      'end': trip.end,
      'companions': trip.companions,
      'style': trip.coverStyle.name,
      'cover': trip.cover == null ? null : base64Encode(trip.cover!),
    },
    'activities': [
      for (final a in activities)
        {
          'day': a.day,
          'title': a.title,
          'kind': a.kind.name,
          'minute': a.minute,
          'duration': a.duration,
          'place': a.place,
          'notes': a.notes,
          'zone': a.zone,
        },
    ],
    'finance': finance,
    'allowances': [
      for (final a in allowances)
        {
          'id': a.id,
          'traveler': a.traveler,
          'bag': a.bag.name,
          'name': a.name,
          'limit': a.limitGrams,
          'empty': a.emptyGrams,
        },
    ],
    'packing': packing.map((p) => p.toJson()).toList(),
  };

  factory BackupTrip.fromJson(Map<String, dynamic> data) {
    final t = backupMap(data['trip']);
    final cover = t['cover'] as String?;
    if (cover != null && cover.length > ((maxCoverBytes + 2) ~/ 3) * 4) {
      throw const FormatException('Capa grande');
    }
    final bytes = cover == null ? null : base64Decode(cover);
    if (bytes != null &&
        (bytes.length < 4 ||
            bytes[0] != 255 ||
            bytes[1] != 216 ||
            bytes[bytes.length - 2] != 255 ||
            bytes.last != 217)) {
      throw const FormatException('Capa inválida');
    }
    final trip = Trip(
      title: t['title'] as String,
      destination: t['destination'] as String,
      country: t['country'] as String,
      kind: TripKind.values.byName(t['kind'] as String),
      status: TripStatus.values.byName(t['status'] as String),
      start: t['start'] as String?,
      end: t['end'] as String?,
      companions: List<String>.from(t['companions'] as List),
      coverStyle: CoverStyle.values.byName(t['style'] as String),
      cover: bytes,
    );
    final activities = [
      for (final a in backupRows(data['activities']))
        ItineraryActivity(
          tripId: 1,
          day: a['day'] as String,
          title: a['title'] as String,
          kind: ActivityKind.values.byName(a['kind'] as String),
          minute: a['minute'] as int?,
          duration: a['duration'] as int?,
          place: a['place'] as String,
          notes: a['notes'] as String,
          zone: a['zone'] as String,
        ),
    ];
    final finance = backupRows(data['finance']);
    final allowances = [
      for (final a in backupRows(data['allowances']))
        BagAllowance(
          id: a['id'] as String?,
          traveler: a['traveler'] as String,
          bag: BagKind.values.byName(a['bag'] as String),
          name: a['name'] as String,
          limitGrams: a['limit'] as int?,
          emptyGrams: a['empty'] as int,
        ),
    ];
    final packing = backupRows(data['packing'])
        .map(PackingItem.fromJson)
        .toList();
    if (trip.validate() != null ||
        activities.any((a) => a.validate() != null) ||
        finance.any((x) => FinanceEntry.fromJson(1, 1, x).validate() != null) ||
        allowances.any((a) => !a.valid) ||
        packing.any((p) => p.validate() != null)) {
      throw const FormatException('Registro inválido');
    }
    return BackupTrip(trip, activities, finance, allowances, packing);
  }
}

class TravelBackup {
  const TravelBackup(this.trips);
  final List<BackupTrip> trips;
  int get coverBytes =>
      trips.fold(0, (sum, t) => sum + (t.trip.cover?.length ?? 0));
  int get records => trips.fold(
    trips.length,
    (sum, t) =>
        sum +
        t.activities.length +
        t.finance.length +
        t.allowances.length +
        t.packing.length,
  );
  void validate() {
    if (trips.isEmpty ||
        trips.length > backupTripLimit ||
        records > backupRecordLimit ||
        coverBytes > backupCoverLimit) {
      throw const FormatException('Limite acumulado do backup excedido');
    }
  }

  Uint8List encode() {
    validate();
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': 'miau-viagens-portable',
          'version': 1,
          'trips': trips.map((t) => t.toJson()).toList(),
        }),
      ),
    );
    if (bytes.length > backupPlainLimit) {
      throw const FormatException(
        'Backup acima de 16 MiB antes da criptografia',
      );
    }
    return bytes;
  }

  factory TravelBackup.decode(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > backupPlainLimit) {
      throw const FormatException('Tamanho inválido');
    }
    final value = backupMap(jsonDecode(utf8.decode(bytes)));
    if (value['format'] != 'miau-viagens-portable' || value['version'] != 1) {
      throw const FormatException('Formato não suportado');
    }
    final raw = value['trips'] as List;
    if (raw.isEmpty || raw.length > backupTripLimit) {
      throw const FormatException('Limite de viagens');
    }
    final result = TravelBackup(
      raw.map((t) => BackupTrip.fromJson(backupMap(t))).toList(),
    );
    result.validate();
    return result;
  }
  String get digest => sha256.convert(encode()).toString();
}

abstract interface class BackupStore {
  Future<TravelBackup> prepareBackup(BackupSelection selection);
  Future<int> restoreBackup(TravelBackup backup);
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'finance.dart';
import 'itinerary.dart';
import 'packing.dart';
import 'passport.dart';
import 'places.dart';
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
    this.passport = false,
  });
  final List<int> tripIds;
  final bool covers, finance, packing, passport;
}

/// Portable stamp: the enclosing BackupTrip is its only trip association.
/// Neither local primary keys nor external/shared identifiers are exported.
class BackupPassportVisit {
  const BackupPassportVisit({
    required this.day,
    required this.country,
    required this.city,
    this.region = '',
    this.point,
  });

  factory BackupPassportVisit.fromVisit(PassportVisit visit) =>
      BackupPassportVisit(
        day: visit.day,
        country: visit.country,
        city: visit.city,
        region: visit.region,
        point: visit.point,
      );

  factory BackupPassportVisit.fromJson(Map<String, dynamic> json) {
    // Fail closed on identities: this format never accepts an external trip
    // reference. A stamp cannot be redirected to an existing local trip.
    if (json.keys.any(
      (key) =>
          !const ['day', 'country', 'city', 'region', 'point'].contains(key),
    )) {
      throw const FormatException('Formato de carimbo inválido');
    }
    final rawPoint = json['point'];
    if (rawPoint != null) {
      final point = backupMap(rawPoint);
      if (point.keys.length != 2 ||
          !point.containsKey('lat') ||
          !point.containsKey('lon')) {
        throw const FormatException('Coordenadas de carimbo inválidas');
      }
    }
    return BackupPassportVisit(
      day: json['day'] as String,
      country: json['country'] as String,
      city: json['city'] as String,
      region: json['region'] as String,
      point: rawPoint == null
          ? null
          : Coordinates.fromJson(backupMap(rawPoint)),
    );
  }

  final String day, country, city, region;
  final Coordinates? point;

  PassportVisit toVisit(int tripId, String id) => PassportVisit(
    id: id,
    tripId: tripId,
    day: day,
    country: country.trim(),
    city: city.trim(),
    region: region.trim(),
    point: point,
  );

  // Use the same validation and normalization as actual passport storage.
  PassportVisit get _validationVisit =>
      toVisit(1, '00000000000000000000000000000000');
  String get uniqueKey => _validationVisit.uniqueKey;
  void validate(DateTime today) {
    // Preserve the model's field lengths even before trimming.
    if (country.length > 100 ||
        city.length > 160 ||
        region.length > 100 ||
        _validationVisit.validate(today) != null) {
      throw const FormatException('Carimbo inválido');
    }
  }

  Map<String, Object?> toJson() => {
    'day': day,
    'country': country.trim(),
    'city': city.trim(),
    'region': region.trim(),
    'point': point?.toJson(),
  };
}

class BackupTrip {
  const BackupTrip(
    this.trip,
    this.activities,
    this.finance,
    this.allowances,
    this.packing, {
    this.passport = const [],
  });
  final Trip trip;
  final List<ItineraryActivity> activities;
  final List<Map<String, dynamic>> finance;
  final List<BagAllowance> allowances;
  final List<PackingItem> packing;
  final List<BackupPassportVisit> passport;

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
    // Preserve the exact v1 representation/receipt when no stamps are present.
    if (passport.isNotEmpty)
      'passport':
          (passport.toList()
                ..sort((a, b) => a.uniqueKey.compareTo(b.uniqueKey)))
              .map((v) => v.toJson())
              .toList(),
  };

  factory BackupTrip.fromJson(
    Map<String, dynamic> data, {
    bool allowPassport = false,
  }) {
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
    final List<BackupPassportVisit> passport;
    if (data.containsKey('passport')) {
      if (!allowPassport) {
        throw const FormatException('Carimbos exigem backup versão 2');
      }
      final raw = data['passport'];
      if (raw is! List || raw.length > backupRecordLimit) {
        throw const FormatException('Limite de carimbos');
      }
      passport = raw
          .map((v) => BackupPassportVisit.fromJson(backupMap(v)))
          .toList();
    } else {
      passport = const [];
    }
    if (trip.validate() != null ||
        activities.any((a) => a.validate() != null) ||
        finance.any((x) => FinanceEntry.fromJson(1, 1, x).validate() != null) ||
        allowances.any((a) => !a.valid) ||
        packing.any((p) => p.validate() != null)) {
      throw const FormatException('Registro inválido');
    }
    return BackupTrip(
      trip,
      activities,
      finance,
      allowances,
      packing,
      passport: passport,
    );
  }
}

class TravelBackup {
  const TravelBackup(this.trips);
  final List<BackupTrip> trips;
  int get coverBytes =>
      trips.fold(0, (sum, t) => sum + (t.trip.cover?.length ?? 0));
  int get passportCount => trips.fold(0, (sum, t) => sum + t.passport.length);
  int get records => trips.fold(
    trips.length,
    (sum, t) =>
        sum +
        t.activities.length +
        t.finance.length +
        t.allowances.length +
        t.packing.length +
        t.passport.length,
  );
  void validate() {
    if (trips.isEmpty ||
        trips.length > backupTripLimit ||
        records > backupRecordLimit ||
        coverBytes > backupCoverLimit) {
      throw const FormatException('Limite acumulado do backup excedido');
    }
    final today = DateTime.now();
    for (final trip in trips) {
      final keys = <String>{};
      for (final stamp in trip.passport) {
        stamp.validate(today);
        if (!keys.add(stamp.uniqueKey)) {
          throw const FormatException('Carimbos duplicados na mesma viagem');
        }
      }
    }
  }

  Uint8List encode() {
    validate();
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': 'miau-viagens-portable',
          // Older readers must refuse rather than silently discard stamps.
          'version': passportCount > 0 ? 2 : 1,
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
    final version = value['version'];
    if (value['format'] != 'miau-viagens-portable' ||
        (version != 1 && version != 2)) {
      throw const FormatException('Formato não suportado');
    }
    final raw = value['trips'] as List;
    if (raw.isEmpty || raw.length > backupTripLimit) {
      throw const FormatException('Limite de viagens');
    }
    final result = TravelBackup(
      raw
          .map(
            (t) =>
                BackupTrip.fromJson(backupMap(t), allowPassport: version == 2),
          )
          .toList(),
    );
    result.validate();
    if (version == 2 && result.passportCount == 0) {
      throw const FormatException('Backup versão 2 sem carimbos');
    }
    return result;
  }
  String get digest => sha256.convert(encode()).toString();
}

abstract interface class BackupStore {
  Future<TravelBackup> prepareBackup(BackupSelection selection);
  Future<int> restoreBackup(TravelBackup backup);
}

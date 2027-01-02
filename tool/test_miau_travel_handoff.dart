import 'dart:convert';
import 'dart:io' show stdout;

// Standalone codec test deliberately runs without package resolution.
// ignore: avoid_relative_lib_imports
import '../lib/miau_travel_handoff.dart';

void check(bool condition) {
  if (!condition) throw StateError('Contract assertion failed');
}

void rejects(void Function() call) {
  try {
    call();
  } on FormatException {
    return;
  }
  throw StateError('Invalid handoff was accepted');
}

void runHandoffContractTests() {
  final duo = TravelHandoff(
    action: TravelHandoffAction.duo,
    title: 'Viagem a dois 🐈',
    start: '2027-07-15',
    end: '2027-07-29',
    destination: 'Tallinn',
  );
  final carro = TravelHandoff(
    action: TravelHandoffAction.carro,
    title: 'Passeio rodoviário',
    start: '2027-07-15',
  );
  final remedios = TravelHandoff(
    action: TravelHandoffAction.remedios,
    start: '2027-07-15',
    end: '2027-07-29',
  );
  final boxd = TravelHandoff(
    action: TravelHandoffAction.boxd,
    title: 'Livro para a viagem',
    mediaKind: 'book',
  );
  for (final handoff in [duo, carro, remedios, boxd]) {
    final raw = handoff.encode();
    check(TravelHandoff.decode(raw, handoff.action).encode() == raw);
    for (final different in TravelHandoffAction.values.where(
      (a) => a != handoff.action,
    )) {
      rejects(() => TravelHandoff.decode(raw, different));
    }
    final unknown = raw.replaceFirst('"version":1', '"version":2');
    rejects(() => TravelHandoff.decode(unknown, handoff.action));
    final extra = raw.replaceFirst('"schema":', '"token":"secret","schema":');
    rejects(() => TravelHandoff.decode(extra, handoff.action));
    final duplicate = raw.replaceFirst(
      '"version":1',
      '"version":1,"version":1',
    );
    rejects(() => TravelHandoff.decode(duplicate, handoff.action));
  }
  check(carro.fields.keys.toSet().length == 2);
  check(remedios.fields.keys.toSet().length == 2);
  check(!remedios.encode().contains('title'));
  final dirty = jsonDecode(carro.encode()) as Map<String, dynamic>;
  (dirty['payload'] as Map<String, dynamic>)['vehicleId'] = 'private-123';
  rejects(
    () => TravelHandoff.decode(jsonEncode(dirty), TravelHandoffAction.carro),
  );
  rejects(
    () => TravelHandoff(
      action: TravelHandoffAction.carro,
      title: 'x',
      start: '2027-02-30',
    ),
  );
  rejects(
    () => TravelHandoff(
      action: TravelHandoffAction.carro,
      title: 'x\u0000y',
      start: '2027-02-01',
    ),
  );
  rejects(
    () => TravelHandoff(
      action: TravelHandoffAction.duo,
      title: 'x',
      start: '2027-02-01',
      end: '2027-01-01',
    ),
  );
  rejects(
    () => TravelHandoff(
      action: TravelHandoffAction.remedios,
      start: '2027-01-01',
      end: '2028-02-01',
    ),
  );
  rejects(
    () => TravelHandoff(
      action: TravelHandoffAction.boxd,
      title: 'x',
      mediaKind: 'url',
    ),
  );
  rejects(() => TravelHandoff.decode('x' * 5000, TravelHandoffAction.carro));
}

void main() {
  runHandoffContractTests();
  stdout.writeln('Miau Travel handoff: all contract assertions passed');
}

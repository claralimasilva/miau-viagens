import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_viagens/preferences.dart';

void main() {
  test('preferências reais sobrevivem ao fechamento do SQLite', () async {
    final directory = await Directory.systemTemp.createTemp('viagens-test');
    final file = File('${directory.path}/preferences.sqlite');
    var database = LocalDatabase(NativeDatabase(file));
    try {
      expect((await database.load()).welcomed, isFalse);
      await database.save(
        const Preferences(
          welcomed: true,
          appearance: Appearance.night,
          palette: 'lavender',
          tab: 4,
        ),
      );
      await database.close();
      database = LocalDatabase(NativeDatabase(file));
      final reopened = await database.load();
      expect(reopened.welcomed, isTrue);
      expect(reopened.appearance, Appearance.night);
      expect(reopened.palette, 'lavender');
      expect(reopened.tab, 4);
      await expectLater(
        database.save(reopened.copyWith(tab: 99)),
        throwsA(anything),
      );
      expect((await database.load()).tab, 4);
    } finally {
      await database.close();
      await directory.delete(recursive: true);
    }
  });
}

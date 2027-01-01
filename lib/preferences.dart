import 'package:drift/drift.dart';

enum Appearance { automatic, day, night }

class Preferences {
  const Preferences({
    this.welcomed = false,
    this.appearance = Appearance.automatic,
    this.palette = 'original',
    this.tab = 0,
  });

  final bool welcomed;
  final Appearance appearance;
  final String palette;
  final int tab;

  Preferences copyWith({
    bool? welcomed,
    Appearance? appearance,
    String? palette,
    int? tab,
  }) => Preferences(
    welcomed: welcomed ?? this.welcomed,
    appearance: appearance ?? this.appearance,
    palette: palette ?? this.palette,
    tab: tab ?? this.tab,
  );
}

abstract interface class PreferenceStore {
  Future<Preferences> load();
  Future<void> save(Preferences value);
}

/// The only schema in Batch 1 is local application preferences.
/// Future domain tables will use explicit, non-destructive migrations.
class LocalDatabase extends GeneratedDatabase implements PreferenceStore {
  LocalDatabase(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('''
        CREATE TABLE preferences (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          welcomed INTEGER NOT NULL CHECK (welcomed IN (0, 1)),
          appearance TEXT NOT NULL,
          palette TEXT NOT NULL,
          tab INTEGER NOT NULL CHECK (tab BETWEEN 0 AND 4)
        )
      ''');
    },
  );

  @override
  Future<Preferences> load() async {
    final row = await customSelect(
      'SELECT welcomed, appearance, palette, tab FROM preferences WHERE id = 1',
    ).getSingleOrNull();
    if (row == null) return const Preferences();
    final appearance = row.read<String>('appearance');
    final tab = row.read<int>('tab');
    return Preferences(
      welcomed: row.read<int>('welcomed') == 1,
      appearance: Appearance.values.firstWhere(
        (value) => value.name == appearance,
        orElse: () => Appearance.automatic,
      ),
      palette: row.read<String>('palette'),
      tab: tab >= 0 && tab < 5 ? tab : 0,
    );
  }

  @override
  Future<void> save(Preferences value) async {
    await customStatement(
      '''
      INSERT INTO preferences (id, welcomed, appearance, palette, tab)
      VALUES (1, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        welcomed = excluded.welcomed,
        appearance = excluded.appearance,
        palette = excluded.palette,
        tab = excluded.tab
      ''',
      [
        value.welcomed ? 1 : 0,
        value.appearance.name,
        value.palette,
        value.tab,
      ],
    );
  }
}

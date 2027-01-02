import 'dart:io';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'preferences.dart';
import 'travel_bridge.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Bootstrap());
}

class Bootstrap extends StatefulWidget {
  const Bootstrap({super.key});

  @override
  State<Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<Bootstrap> {
  LocalDatabase? _database;
  late Future<Preferences> _opening = _open();

  Future<Preferences> _open() async {
    final directory = await getApplicationSupportDirectory();
    final database = LocalDatabase(
      NativeDatabase.createInBackground(
        File(path.join(directory.path, 'miau_viagens.sqlite')),
      ),
      coverDirectory: Directory(path.join(directory.path, 'trip-covers')),
      reminderResolver: const TravelBridge().resolve,
    );
    try {
      final preferences = await database.load();
      if (!mounted) {
        throw StateError('Aplicativo encerrado');
      }
      _database = database;
      return preferences;
    } catch (_) {
      if (_database != database) await database.close();
      rethrow;
    }
  }

  @override
  void dispose() {
    _database?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Preferences>(
      future: _opening,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return ViagensApp(
            store: _database!,
            initial: snapshot.data!,
            trips: _database!,
          );
        }
        return MaterialApp(
          theme: miauTheme(Brightness.light),
          darkTheme: miauTheme(Brightness.dark),
          home: Scaffold(
            body: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: snapshot.hasError
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Não foi possível abrir os dados locais. '
                              'Nenhum dado foi apagado.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () {
                                setState(() => _opening = _open());
                              },
                              child: const Text('Tentar novamente'),
                            ),
                          ],
                        )
                      : const CircularProgressIndicator(
                          semanticsLabel: 'Abrindo dados locais',
                        ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

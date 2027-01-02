import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'collaboration_background.dart';
import 'cover_cloud.dart';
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
    await CollaborationBackground.awaitForeground();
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
      CoverCloud.instance.purgeCollaborationCache = database.clearSharedCache;
      await CollaborationBackground.instance.initialize(database);
      if (!mounted) throw StateError('Aplicativo encerrado');
      _database = database;
      return preferences;
    } catch (_) {
      if (_database != database) {
        CollaborationBackground.instance.detach(database);
        CoverCloud.instance.purgeCollaborationCache = null;
        await database.close();
      }
      rethrow;
    }
  }

  @override
  void dispose() {
    final database = _database;
    if (database != null) {
      CollaborationBackground.instance.detach(database);
      CoverCloud.instance.purgeCollaborationCache = null;
      database.close();
    }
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
                      ? SingleChildScrollView(
                          child: Column(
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
                          ),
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

/// Android JobScheduler entrypoint. The native coordinator grants exclusive
/// access before this engine starts; never launch this entrypoint manually.
@pragma('vm:entry-point')
Future<void> collaborationBackgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('br.com.miau.viagens/collaboration-background');
  LocalDatabase? database;
  var retry = true;
  try {
    if (await channel.invokeMethod<bool>('shouldContinue') != true) {
      return;
    }
    final directory = await getApplicationSupportDirectory();
    final file = File(path.join(directory.path, 'miau_viagens.sqlite'));
    // A background job must not create a database or start a new migration.
    // Its Android app-version lease was established after UI initialization.
    if (!await file.exists()) {
      retry = false;
      return;
    }
    database = LocalDatabase(NativeDatabase.createInBackground(file));
    await database.load();
    CoverCloud.instance.purgeCollaborationCache = database.clearSharedCache;
    retry = await CollaborationBackground.instance.runOnce(
      headlessStore: database,
    );
  } catch (_) {
    // No private data or credential details enter Android logs.
  } finally {
    try {
      CoverCloud.instance.purgeCollaborationCache = null;
      if (database != null) await database.close();
    } finally {
      await channel.invokeMethod<void>('finish', retry);
    }
  }
}

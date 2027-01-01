import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Public release metadata only; no account, telemetry or travel data.
class AppUpdates extends ChangeNotifier {
  AppUpdates({
    this.channel = const MethodChannel('br.com.miau.viagens/update'),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    channel.setMethodCallHandler((call) async {
      if (!_disposed && downloading && call.method == 'progress') {
        final raw = call.arguments;
        if (raw is int) {
          progress = raw < 0 ? null : (raw / 100).clamp(0.0, 1.0).toDouble();
          notifyListeners();
        }
      }
    });
  }

  static bool get supported =>
      kReleaseMode &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;
  static final instance = AppUpdates();
  final MethodChannel channel;
  final DateTime Function() _now;
  bool _disposed = false;
  bool checking = false;
  bool downloading = false;
  bool installing = false;
  bool downloaded = false;
  bool _failed = false;
  String? installedVersion;
  String? version;
  int? availableCode;
  DateTime? checkedAt;
  String? message;
  double? progress;

  bool get busy => checking || downloading || installing;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> check({bool manual = false}) async {
    if (_disposed || busy) return;
    final last = checkedAt;
    if (!manual && last != null) {
      final elapsed = _now().difference(last);
      if (!elapsed.isNegative &&
          elapsed < Duration(minutes: _failed ? 15 : 360)) {
        return;
      }
    }
    checking = true;
    message = null;
    _notify();
    try {
      final installed = await channel.invokeMapMethod<String, dynamic>(
        'installed',
      );
      if (_disposed) return;
      installedVersion = installed?['version'] as String?;
      final result = await channel.invokeMapMethod<String, dynamic>('check', {
        'manual': manual,
      });
      if (_disposed) return;
      if (result == null) throw StateError('Manifesto indisponível');
      final published = result['published'] as bool;
      final code = result['versionCode'] as int;
      final installedCode = installed?['versionCode'] as int?;
      if (installedCode == null || code < 0 || published != (code > 0)) {
        throw StateError('Manifesto inválido');
      }
      version = published ? result['version'] as String : null;
      availableCode = published && code > installedCode ? code : null;
      downloaded = availableCode != null && result['downloaded'] == true;
      _failed = false;
      final stamp = result['checkedAt'];
      checkedAt = stamp is int
          ? DateTime.fromMillisecondsSinceEpoch(stamp)
          : _now();
      if (!published) {
        message = 'O canal oficial ainda não publicou uma versão.';
      } else if (availableCode == null) {
        // An older feed is not evidence that this installation is the latest.
        message = code == installedCode
            ? 'Você está na versão mais recente.'
            : 'O canal informa uma versão anterior à instalada.';
      } else {
        message = downloaded
            ? 'Versão $version baixada. Revise e instale quando quiser.'
            : 'Versão $version disponível.';
      }
    } catch (_) {
      _failed = true;
      checkedAt = _now();
      // Preserve known metadata/download state; never claim a failed check is up to date.
      message = 'Não foi possível consultar a versão. O app funciona offline.';
    } finally {
      checking = false;
      _notify();
    }
  }

  Future<void> download() async {
    final code = availableCode;
    if (_disposed || code == null || busy || downloaded) return;
    downloading = true;
    progress = null;
    message = null;
    _notify();
    try {
      final result = await channel.invokeMethod<String>('download', {
        'versionCode': code,
      });
      if (_disposed) return;
      if (result != 'downloaded') throw StateError('Download não confirmado');
      downloaded = true;
      message = 'APK baixado e verificado. Pronto para instalar.';
    } catch (_) {
      message = 'Não foi possível baixar ou verificar o APK. Tente novamente.';
    } finally {
      downloading = false;
      progress = null;
      _notify();
    }
  }

  Future<void> install() async {
    final code = availableCode;
    if (_disposed || code == null || busy || !downloaded) return;
    installing = true;
    message = null;
    _notify();
    try {
      final result = await channel.invokeMethod<String>('install', {
        'versionCode': code,
      });
      if (_disposed) return;
      if (result == 'permission') {
        message = 'Autorize este app a instalar atualizações e volte para tocar em Instalar atualização.';
      } else if (result == 'installer') {
        message = 'Confirme a atualização no instalador do Android.';
      } else {
        throw StateError('Instalador não aberto');
      }
    } on PlatformException catch (error) {
      // The native layer distinguishes an unavailable installer from invalid bytes.
      if (error.code == 'update') downloaded = false;
      message = error.code == 'install'
          ? 'Não foi possível abrir o instalador. Tente novamente.'
          : 'Não foi possível iniciar a instalação. Verifique a versão novamente.';
    } catch (_) {
      message = 'Não foi possível iniciar a instalação.';
    } finally {
      installing = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}

class UpdateSettings extends StatelessWidget {
  const UpdateSettings({super.key, this.controller});

  final AppUpdates? controller;

  @override
  Widget build(BuildContext context) {
    if (controller == null && !AppUpdates.supported) {
      return const SizedBox.shrink();
    }
    final updates = controller ?? AppUpdates.instance;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Atualizações', style: Theme.of(context).textTheme.titleLarge),
          if (updates.installedVersion != null)
            Text('Instalada: ${updates.installedVersion}'),
          if (updates.message != null)
            Semantics(liveRegion: true, child: Text(updates.message!)),
          if (updates.downloading || updates.installing) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: updates.progress,
              semanticsLabel: updates.installing
                  ? 'Verificando instalação'
                  : 'Baixando APK',
            ),
            Text(
              updates.installing
                  ? 'Verificando instalação…'
                  : 'Baixando e verificando o APK…',
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: updates.busy
                    ? null
                    : () => updates.check(manual: true),
                child: Text(
                  updates.checking ? 'Verificando…' : 'Verificar atualizações',
                ),
              ),
              if (updates.availableCode != null)
                FilledButton(
                  onPressed: updates.busy
                      ? null
                      : updates.downloaded
                      ? updates.install
                      : updates.download,
                  child: Text(
                    updates.downloaded ? 'Instalar atualização' : 'Baixar APK',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Checks once on entering the app and after a real resume, respecting the cache.
class UpdateNotice extends StatefulWidget {
  const UpdateNotice({super.key, required this.child, this.controller});

  final Widget child;
  final AppUpdates? controller;

  @override
  State<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends State<UpdateNotice>
    with WidgetsBindingObserver {
  AppUpdates? _updates;
  int? _shown;
  bool _scheduled = false;
  bool _backgrounded = false;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null && !AppUpdates.supported) return;
    _updates = widget.controller ?? AppUpdates.instance;
    _updates!.addListener(_notifyUpdate);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_updates!.check());
    });
  }

  void _notifyUpdate() {
    final code = _updates?.availableCode;
    if (code == null || code == _shown || _scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || _updates?.availableCode != code) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      _shown = code;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Miau Viagens ${_updates!.version} disponível. Confira em Ajustes.',
          ),
        ),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      final updates = _updates;
      if (updates != null) unawaited(updates.check());
    }
  }

  @override
  void dispose() {
    _updates?.removeListener(_notifyUpdate);
    if (_updates != null) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

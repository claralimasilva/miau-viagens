import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class ReminderPrecision {
  const ReminderPrecision({
    required this.requested,
    required this.available,
    required this.exact,
    this.recoveryPending = false,
  });

  final bool requested;
  final bool available;
  final bool exact;
  final bool recoveryPending;

  factory ReminderPrecision.fromMap(Map<String, dynamic> value) {
    final requested = value['requested'];
    final available = value['available'];
    final mode = value['mode'];
    if (requested is! bool ||
        available is! bool ||
        (mode != 'exact' && mode != 'inexact') ||
        (mode == 'exact' && (!requested || !available))) {
      throw StateError('Estado de precisão inválido');
    }
    return ReminderPrecision(
      requested: requested,
      available: available,
      exact: mode == 'exact',
      recoveryPending: value['recoveryPending'] == true,
    );
  }
}

class TravelPrecisionBridge {
  const TravelPrecisionBridge();
  static const _channel = MethodChannel('br.com.miau.viagens/travel');

  Future<ReminderPrecision> status() => _read('precision');
  Future<ReminderPrecision> reconcile() => _read('reconcile');
  Future<ReminderPrecision> setPrecise(bool value) =>
      _read('setPrecise', value);
  Future<bool> openExactSettings() async =>
      await _channel.invokeMethod<bool>('exactSettings') ?? false;

  Future<ReminderPrecision> _read(String method, [Object? argument]) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      method,
      argument,
    );
    if (result == null) throw StateError('Estado de precisão indisponível');
    return ReminderPrecision.fromMap(result);
  }
}

/// App-wide opt-in, separate from notification permission and individual alarms.
class TravelPrecisionCard extends StatefulWidget {
  const TravelPrecisionCard({
    super.key,
    this.bridge = const TravelPrecisionBridge(),
  });

  final TravelPrecisionBridge bridge;

  @override
  State<TravelPrecisionCard> createState() => _TravelPrecisionCardState();
}

class _TravelPrecisionCardState extends State<TravelPrecisionCard>
    with WidgetsBindingObserver {
  ReminderPrecision? _status;
  bool _busy = false;
  bool _refreshPending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _perform(
    Future<void> Function() operation, {
    bool refresh = false,
  }) async {
    if (_busy) {
      if (refresh) _refreshPending = true;
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Não foi possível confirmar o modo. Tente novamente.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_refreshPending) {
          _refreshPending = false;
          _refresh();
        }
      }
    }
  }

  Future<void> _refresh() => _perform(() async {
    final status = await widget.bridge.status();
    if (mounted) setState(() => _status = status);
  }, refresh: true);

  Future<void> _recover() => _perform(() async {
    final result = await widget.bridge.reconcile();
    if (mounted) setState(() => _status = result);
  });

  Future<void> _toggle(bool value) => _perform(() async {
    final result = await widget.bridge.setPrecise(value);
    if (mounted) setState(() => _status = result);
  });

  Future<void> _openSettings() => _perform(() async {
    if (!await widget.bridge.openExactSettings()) {
      throw StateError('Ajustes indisponíveis');
    }
  });

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (status != null)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Lembretes mais pontuais'),
                subtitle: const Text('Vale para todos os lembretes do app'),
                value: status.requested,
                onChanged: _busy ? null : _toggle,
              )
            else
              Text(
                'Precisão dos lembretes',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            if (status != null)
              Text(
                status.exact
                    ? 'Horário exato permitido pelo Android.'
                    : status.requested
                    ? 'Acesso a alarmes exatos não ativo. Os lembretes continuam aproximados.'
                    : 'Horário aproximado, com menor consumo de bateria.',
              ),
            if (status != null && status.requested && !status.available)
              OutlinedButton(
                onPressed: _busy ? null : _openSettings,
                child: const Text('Permitir alarmes exatos'),
              ),
            if (status?.recoveryPending == true) ...[
              const Text(
                'Alguns lembretes precisam ser recuperados. Confira também '
                'se as notificações estão permitidas.',
              ),
              OutlinedButton(
                onPressed: _busy ? null : _recover,
                child: const Text('Recuperar lembretes'),
              ),
            ],
            const SizedBox(height: 4),
            const Text(
              'Mesmo com acesso exato, restrições do aparelho podem atrasar '
              'avisos. Após reiniciar, desbloqueie o aparelho. Após forçar '
              'a parada, reabra o Miau Viagens.',
            ),
            if (_error != null) ...[
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton(
                onPressed: _busy ? null : _refresh,
                child: const Text('Tentar novamente'),
              ),
            ],
            if (_busy) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'miau_travel_handoff.dart';
import 'trips.dart';

class MiauIntegrationPage extends StatefulWidget {
  const MiauIntegrationPage({super.key, required this.trips});
  final List<Trip> trips;

  @override
  State<MiauIntegrationPage> createState() => _MiauIntegrationPageState();
}

class _MiauIntegrationPageState extends State<MiauIntegrationPage> {
  final _media = TextEditingController();
  int? _tripId;
  String _kind = 'book';
  bool _busy = false;
  bool _includeDestination = false;
  String? _message;

  Trip? get _trip => widget.trips.where((t) => t.id == _tripId).firstOrNull;

  @override
  void dispose() {
    _media.dispose();
    super.dispose();
  }

  String _label(TravelHandoffAction a) => switch (a) {
    TravelHandoffAction.duo => 'Miau Duo',
    TravelHandoffAction.carro => 'Miau Carro',
    TravelHandoffAction.remedios => 'Miau Remédios',
    TravelHandoffAction.boxd => 'Miauboxd',
  };

  Future<void> _prepare(TravelHandoffAction action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final trip = _trip;
      if (action != TravelHandoffAction.boxd &&
          (trip == null || trip.start == null || trip.end == null)) {
        throw const FormatException('Escolha uma viagem com datas definidas.');
      }
      final handoff = switch (action) {
        TravelHandoffAction.duo => TravelHandoff(
          action: action,
          title: trip!.title,
          start: trip.start,
          end: trip.end,
          destination: _includeDestination ? trip.destination : null,
        ),
        TravelHandoffAction.carro => TravelHandoff(
          action: action,
          title: trip!.title,
          start: trip.start,
        ),
        TravelHandoffAction.remedios => TravelHandoff(
          action: action,
          start: trip!.start,
          end: trip.end,
        ),
        TravelHandoffAction.boxd => TravelHandoff(
          action: action,
          title: _media.text,
          mediaKind: _kind,
        ),
      };
      final preview = <String>[
        if (handoff.fields['title'] case final title?) 'Título: $title',
        if (handoff.fields['start'] case final start?)
          'Início: ${formatDate(start)}',
        if (handoff.fields['end'] case final end?) 'Fim: ${formatDate(end)}',
        if (handoff.fields['destination'] case final destination?)
          'Destino: $destination',
        if (handoff.fields['mediaKind'] case final kind?)
          'Tipo: ${_mediaLabels[kind]}',
      ].join('\n');
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: Text('Copiar para ${_label(action)}?'),
          content: Text(
            '$preview\n\nSomente esses campos serão copiados para a área de transferência do Android. '
            'Nenhum dado será enviado pela internet. O app de destino precisa reconhecer o formato e pedir sua confirmação. '
            'Outros apps com acesso à área de transferência podem enxergar o conteúdo; copie somente o que deseja compartilhar.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Copiar'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      await Clipboard.setData(ClipboardData(text: handoff.encode()));
      if (mounted) {
        setState(
          () => _message =
              'Dados copiados. Abra ${_label(action)} e use Colar do Miau Viagens quando essa opção estiver disponível. Nenhum registro foi criado.',
        );
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => _message = e.message.toString());
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _message = 'Não foi possível copiar. Nenhum registro foi criado.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _mediaLabels = {
    'book': 'Livro',
    'movie': 'Filme',
    'series': 'Série',
    'anime': 'Anime',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Outros Miau Apps')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Copie dados selecionados. Os receptores compatíveis ainda não foram publicados.',
          ),
          const SizedBox(height: 16),
          DropdownButton<int>(
            key: const Key('handoff-trip'),
            value: _tripId,
            isExpanded: true,
            itemHeight: null,
            hint: const Text('Escolher viagem'),
            items: [
              for (final trip in widget.trips)
                if (trip.id != null)
                  DropdownMenuItem(value: trip.id!, child: Text(trip.title)),
            ],
            onChanged: _busy
                ? null
                : (id) => setState(() {
                    _tripId = id;
                    _includeDestination = false;
                    _message = null;
                  }),
          ),
          SwitchListTile(
            title: const Text('Incluir destino no plano do Duo'),
            subtitle: const Text('Opcional; desmarcado por padrão.'),
            value: _includeDestination,
            onChanged: _busy || _trip == null
                ? null
                : (yes) => setState(() => _includeDestination = yes),
          ),
          for (final action in [
            TravelHandoffAction.duo,
            TravelHandoffAction.carro,
            TravelHandoffAction.remedios,
          ]) ...[
            const SizedBox(height: 8),
            Text(
              _label(action),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(switch (action) {
              TravelHandoffAction.duo => 'Plano com título, datas e destino apenas se você permitir. Confira no Duo se os planos são compartilhados com seu par.',
              TravelHandoffAction.carro => 'Preencher nome e data de um checklist rodoviário. Selecione o veículo e revise no Carro.',
              _ => 'Somente datas da viagem, para uma futura lista de bagagem. Não envia nomes de remédios, doses ou histórico.',
            }),
            OutlinedButton(
              key: ValueKey('handoff-${action.target}'),
              onPressed: _busy || _trip == null ? null : () => _prepare(action),
              child: Text(
                action == TravelHandoffAction.remedios
                    ? 'Copiar período (formato futuro)'
                    : 'Copiar dados selecionados',
              ),
            ),
          ],
          const Divider(height: 32),
          Text('Miauboxd', style: Theme.of(context).textTheme.titleMedium),
          const Text(
            'Escolha manualmente uma obra para o trajeto. O formato futuro não altera a biblioteca nem procura automaticamente na internet.',
          ),
          TextField(
            controller: _media,
            enabled: !_busy,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Título da obra'),
          ),
          DropdownButton<String>(
            isExpanded: true,
            value: _kind,
            items: [
              for (final e in _mediaLabels.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: _busy
                ? null
                : (kind) {
                    if (kind != null) setState(() => _kind = kind);
                  },
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => _prepare(TravelHandoffAction.boxd),
            child: const Text('Copiar obra (formato futuro)'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null)
            Semantics(liveRegion: true, child: Text(_message!)),
          const SizedBox(height: 16),
          const Text(
            'Miau Launcher: integração indisponível até existir um app e contrato verificados.',
          ),
        ],
      ),
    ),
  );
}

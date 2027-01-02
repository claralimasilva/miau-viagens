import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'miau_glyph.dart';

import 'backup.dart';
import 'backup_cloud.dart';
import 'calendar_sync_page.dart';
import 'miau_integration_page.dart';
import 'cover_cloud.dart';
import 'itinerary.dart';
import 'travel_bridge.dart';
import 'trips.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key, required this.store, required this.trips});
  final BackupStore store;
  final List<Trip> trips;
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  static const _channel = MethodChannel('br.com.miau.viagens/portable-backup');
  final _selected = <int>{};
  bool _covers = true,
      _finance = false,
      _packing = true,
      _passport = true,
      _busy = false,
      _changed = false;
  String? _message;
  bool _restoreView = false;
  TravelBackup? _preview;
  BackupCloud? _previewCloud;
  List<BackupCloudRecord>? _cloudRows;
  String? _listOwner, _listSession;

  bool _stillCurrent(BackupCloud cloud) =>
      CoverCloud.instance.collaborationOwner == cloud.owner &&
      CoverCloud.instance.collaborationSessionKey == cloud.session;
  @override
  void initState() {
    super.initState();
    CoverCloud.instance.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (!mounted) return;
    setState(() {
      if (_listOwner != CoverCloud.instance.collaborationOwner ||
          _listSession != CoverCloud.instance.collaborationSessionKey) {
        _cloudRows = null;
        _listOwner = null;
        _listSession = null;
      }
      if (_previewCloud != null && !_stillCurrent(_previewCloud!)) {
        _preview = null;
        _previewCloud = null;
      }
    });
  }

  @override
  void dispose() {
    CoverCloud.instance.removeListener(_accountChanged);
    super.dispose();
  }

  String _cloudError(Object error) {
    if (error is CoverCloudFailure) {
      return switch (error.statusCode) {
        409 => 'Limite ou conflito no backup. Exclua uma versão antiga ou tente mais tarde.',
        429 => 'Limite de operações atingido. Tente mais tarde.',
        401 || 403 => 'Acesso não autorizado. Confira a Conta Miau.',
        _ => 'Nuvem indisponível. Nenhuma alteração nos dados locais.',
      };
    }
    if (error is FormatException) return error.message;
    return 'Não foi possível acessar o backup cifrado. Os dados locais foram mantidos.';
  }

  Future<void> _refreshCloud() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _cloudRows = null;
    });
    try {
      final cloud = BackupCloud.current();
      final rows = await cloud.list();
      if (mounted && _stillCurrent(cloud)) {
        setState(() {
          _cloudRows = rows;
          _listOwner = cloud.owner;
          _listSession = cloud.session;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _message = _cloudError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeCloud(BackupCloudRecord record) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final cloud = BackupCloud.current();
      if (cloud.owner != _listOwner || cloud.session != _listSession) return;
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Excluir backup da nuvem?'),
          content: const Text(
            'Esta versão cifrada será removida. Suas viagens e arquivos locais não serão alterados.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir backup'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true || !_stillCurrent(cloud)) return;
      await cloud.remove(record);
      if (mounted && _stillCurrent(cloud)) {
        setState(() {
          _cloudRows = null;
          _message = 'Versão excluída da nuvem. Dados locais mantidos.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _message = _cloudError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _password({required bool create}) async {
    return showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(create: create),
    );
  }

  Future<void> _export({bool cloudUpload = false}) async {
    if (_busy || _selected.isEmpty || (cloudUpload && _passport)) return;
    setState(() {
      _busy = true;
      _message = null;
      _preview = null;
      _previewCloud = null;
    });
    Uint8List? plaintext;
    try {
      final cloud = cloudUpload ? BackupCloud.current() : null;
      final snapshot = await widget.store.prepareBackup(
        BackupSelection(
          widget.trips
              .where((t) => _selected.contains(t.id))
              .map((t) => t.id!)
              .toList(),
          covers: _covers,
          finance: _finance,
          packing: _packing,
          passport: _passport && !cloudUpload,
        ),
      );
      plaintext = snapshot.encode();
      if (cloud != null && plaintext.length + 48 > cloudBackupFileLimit) {
        throw const FormatException(
          'O arquivo cifrado ultrapassa 16 MiB na nuvem. Reduza a seleção ou exporte localmente.',
        );
      }
      if (!mounted || (cloud != null && !_stillCurrent(cloud))) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Conferir backup'),
          content: Text(
            '${snapshot.trips.length} viagem(ns), ${snapshot.records} registros. '
            'Capas: ${(snapshot.coverBytes / 1048576).toStringAsFixed(2)} MiB. '
            'Carimbos do passaporte: ${snapshot.passportCount}${_passport && !cloudUpload ? ' (coordenadas quando registradas)' : ' (não incluídos)'}. '
            'Arquivo cifrado: ${((plaintext!.length + 48) / 1048576).toStringAsFixed(2)} MiB. '
            'Cofre, reservas, diário, fotos, sessão e espaços compartilhados não estão incluídos. '
            '${cloudUpload ? 'Salvar uma cópia cifrada na nuvem da Conta Miau atual? Retenção de até 7 dias e 3 versões; o servidor não recebe a senha.' : 'Salvar arquivo local.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Definir senha'),
            ),
          ],
        ),
      );
      if (confirm != true ||
          !mounted ||
          (cloud != null && !_stillCurrent(cloud))) {
        return;
      }
      final password = await _password(create: true);
      if (password == null ||
          !mounted ||
          (cloud != null && !_stillCurrent(cloud))) {
        return;
      }
      final sealed = await _channel.invokeMethod<Uint8List>('encrypt', {
        'bytes': plaintext,
        'password': password,
      });
      if (sealed == null || sealed.length > backupFileLimit) {
        throw const FormatException('Arquivo inválido');
      }
      if (cloud != null) {
        if (!mounted || !_stillCurrent(cloud)) return;
        await cloud.upload(sealed);
        if (mounted && _stillCurrent(cloud)) {
          setState(() {
            _cloudRows = null;
            _message = 'Backup cifrado enviado e conferido na nuvem.';
          });
        }
      } else {
        final saved = await _channel.invokeMethod<bool>('export', sealed);
        if (mounted) {
          setState(
            () => _message = saved == true
                ? 'Arquivo cifrado gravado e conferido.'
                : 'Exportação cancelada.',
          );
        }
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (e) {
      if (mounted) {
        setState(
          () => _message = cloudUpload ? _cloudError(e) : 'Não foi possível exportar. Confira os limites e o destino. Os dados locais foram mantidos.',
        );
      }
    } finally {
      if (plaintext != null) {
        plaintext.fillRange(0, plaintext.length, 0);
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import({BackupCloudRecord? record}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _preview = null;
      _previewCloud = null;
      _message = null;
    });
    Uint8List? plaintext;
    try {
      final cloud = record == null ? null : BackupCloud.current();
      if (cloud != null &&
          (cloud.owner != _listOwner || cloud.session != _listSession)) {
        return;
      }
      final archive = cloud == null
          ? await _channel.invokeMethod<Uint8List>('import')
          : await cloud.download(record!);
      if (archive == null ||
          !mounted ||
          (cloud != null && !_stillCurrent(cloud))) {
        return;
      }
      if (archive.length > backupFileLimit) {
        throw const FormatException('Arquivo acima do limite');
      }
      final password = await _password(create: false);
      if (password == null ||
          !mounted ||
          (cloud != null && !_stillCurrent(cloud))) {
        return;
      }
      plaintext = await _channel.invokeMethod<Uint8List>('decrypt', {
        'bytes': archive,
        'password': password,
      });
      if (plaintext == null) throw const FormatException('Arquivo inválido');
      final preview = TravelBackup.decode(plaintext);
      if (mounted && (cloud == null || _stillCurrent(cloud))) {
        setState(() {
          _preview = preview;
          _previewCloud = cloud;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _message = e is CoverCloudFailure ? _cloudError(e) : 'Não foi possível abrir: senha incorreta, arquivo danificado ou formato incompatível. Nada foi restaurado.',
        );
      }
    } finally {
      if (plaintext != null) plaintext.fillRange(0, plaintext.length, 0);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final preview = _preview;
    if (_busy ||
        preview == null ||
        (_previewCloud != null && !_stillCurrent(_previewCloud!))) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final count = await widget.store.restoreBackup(preview);
      if (mounted) {
        setState(() {
          _changed = _changed || count > 0;
          _preview = null;
          _previewCloud = null;
          _message = count == 0
              ? 'Este mesmo conteúdo já foi restaurado neste aparelho.'
              : '$count viagem(ns) restaurada(s) como novas cópias. Nada existente foi substituído.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Restauração não concluída. Nenhuma viagem existente foi substituída.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !_busy) Navigator.of(context).pop(_changed);
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Backup portátil'),
        leading: IconButton(
          tooltip: 'Voltar',
          onPressed: _busy ? null : () => Navigator.of(context).pop(_changed),
          icon: const MiauGlyph('arrow-left'),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_message != null)
              Semantics(liveRegion: true, child: Text(_message!)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Exportar'),
                  selected: !_restoreView,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() => _restoreView = false),
                ),
                ChoiceChip(
                  label: const Text('Restaurar'),
                  selected: _restoreView,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() => _restoreView = true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_restoreView) ...[
              const Text(
                'Exporte viagens selecionadas em um arquivo cifrado por senha, sem depender de conta. Guarde a senha: não há recuperação.',
              ),
              Text('${_selected.length} viagem(ns) selecionada(s)'),
              if (widget.trips.isEmpty)
                const Text('Nenhuma viagem cadastrada.'),
              for (final trip in widget.trips.where((t) => t.id != null))
                CheckboxListTile(
                  title: Text(trip.title),
                  subtitle: Text(trip.destination),
                  value: _selected.contains(trip.id),
                  onChanged: _busy
                      ? null
                      : (v) => setState(() {
                          if (v == true) {
                            _selected.add(trip.id!);
                          } else {
                            _selected.remove(trip.id);
                          }
                        }),
                ),
              CheckboxListTile(
                title: const Text('Incluir capas'),
                value: _covers,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _covers = v == true),
              ),
              CheckboxListTile(
                title: const Text('Incluir orçamento e despesas'),
                value: _finance,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _finance = v == true),
              ),
              CheckboxListTile(
                title: const Text('Incluir bagagem e malas'),
                value: _packing,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _packing = v == true),
              ),
              CheckboxListTile(
                title: const Text('Incluir carimbos do passaporte'),
                subtitle: const Text(
                  'Datas, locais e coordenadas já registradas das viagens selecionadas. Somente no arquivo local cifrado.',
                ),
                value: _passport,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _passport = v == true),
              ),
              const Text(
                'Roteiro e dados básicos incluídos. Limite: 100 viagens, 10.000 registros, 10 MiB em capas, 16 MiB de dados já serializados.',
              ),
              FilledButton(
                onPressed: _busy || _selected.isEmpty ? null : () => _export(),
                child: const Text('Preparar backup local'),
              ),
              if (BackupCloud.configured) ...[
                OutlinedButton(
                  onPressed:
                      _busy ||
                          _selected.isEmpty ||
                          _passport ||
                          CoverCloud.instance.collaborationOwner == null
                      ? null
                      : () => _export(cloudUpload: true),
                  child: const Text('Guardar backup na nuvem'),
                ),
                const Text(
                  'Na nuvem: até 16 MiB por arquivo cifrado, 3 versões e 7 dias. O envio é opcional.',
                ),
                if (_passport)
                  const Text(
                    'Desmarque os carimbos se quiser enviar uma cópia sem eles para a nuvem.',
                  ),
                if (CoverCloud.instance.collaborationOwner == null)
                  const Text(
                    'Entre na Conta Miau em Ajustes para usar a nuvem.',
                  ),
              ],
            ] else ...[
              if (BackupCloud.configured) ...[
                if (CoverCloud.instance.collaborationOwner == null)
                  const Text(
                    'Entre na Conta Miau em Ajustes para usar a nuvem.',
                  ),
                OutlinedButton(
                  onPressed:
                      _busy || CoverCloud.instance.collaborationOwner == null
                      ? null
                      : _refreshCloud,
                  child: const Text('Ver backups na nuvem'),
                ),
                if (_cloudRows?.isEmpty == true)
                  const Text('Nenhum backup nesta conta.'),
                for (final row in _cloudRows ?? const <BackupCloudRecord>[])
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Backup · ${row.created.toLocal().day}/${row.created.toLocal().month}/${row.created.toLocal().year}',
                          ),
                          Text(
                            '${(row.size / 1048576).toStringAsFixed(2)} MiB · ${row.state == 'ready'
                                ? 'Disponível'
                                : row.state == 'pending'
                                ? 'Envio pendente'
                                : 'Exclusão em andamento'}',
                          ),
                          if (row.ready)
                            OutlinedButton(
                              onPressed: _busy
                                  ? null
                                  : () => _import(record: row),
                              child: const Text('Abrir backup cifrado'),
                            ),
                          TextButton(
                            onPressed: _busy ? null : () => _removeCloud(row),
                            child: const Text('Excluir versão da nuvem'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              const Text(
                'As viagens serão importadas como novas cópias. O arquivo precisa da senha original.',
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _import(),
                child: const Text('Escolher arquivo de backup'),
              ),
              if (_preview != null) ...[
                Text(
                  '${_preview!.trips.length} viagem(ns) verificadas · ${_preview!.records} registros',
                ),
                Text('Carimbos do passaporte: ${_preview!.passportCount}'),
                if (_preview!.passportCount > 0)
                  const Text(
                    'Os carimbos serão vinculados às novas cópias das viagens. Nenhum carimbo existente será alterado.',
                  ),
                for (final item in _preview!.trips) ...[
                  Text(item.trip.title),
                  if (item.passport.isNotEmpty)
                    Text('${item.passport.length} carimbo(s)'),
                ],
                FilledButton(
                  onPressed: _busy ? null : _restore,
                  child: const Text('Restaurar como novas viagens'),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _preview = null;
                          _previewCloud = null;
                        }),
                  child: const Text('Descartar prévia'),
                ),
              ],
            ],
          ],
        ),
      ),
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.create});
  final bool create;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController(), _repeat = TextEditingController();
  String? _error;
  @override
  void dispose() {
    _password.clear();
    _repeat.clear();
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.create ? 'Senha do backup' : 'Desbloquear backup'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Use uma senha exclusiva de pelo menos 12 caracteres.'),
        TextField(
          controller: _password,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 256,
          decoration: const InputDecoration(labelText: 'Senha'),
        ),
        if (widget.create)
          TextField(
            controller: _repeat,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 256,
            decoration: const InputDecoration(labelText: 'Repita a senha'),
          ),
        if (_error != null) Text(_error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          final value = _password.text;
          if (value.length < 12 ||
              value.length > 256 ||
              (widget.create && value != _repeat.text)) {
            setState(
              () => _error = 'Confira o tamanho e a confirmação da senha.',
            );
            return;
          }
          Navigator.pop(context, value);
        },
        child: const Text('Continuar'),
      ),
    ],
  );
}

class CalendarHandoffPage extends StatefulWidget {
  const CalendarHandoffPage({
    super.key,
    required this.trips,
    required this.store,
  });
  final List<Trip> trips;
  final ItineraryStore store;
  @override
  State<CalendarHandoffPage> createState() => _CalendarHandoffPageState();
}

class _CalendarHandoffPageState extends State<CalendarHandoffPage> {
  static const _channel = MethodChannel('br.com.miau.viagens/portable-backup');
  List<ItineraryActivity> _activities = [];
  int? _trip;
  bool _busy = false;
  String? _message;
  final _opened = <int>{};
  Future<void> _load(int? id) async {
    if (id == null || _busy) return;
    setState(() {
      _trip = id;
      _busy = true;
      _activities = [];
      _message = null;
    });
    try {
      final items = await widget.store.listActivities(id);
      if (mounted) setState(() => _activities = items);
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Não foi possível abrir o roteiro.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send(ItineraryActivity a) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final allDay = a.minute == null;
      final zone = a.zone.trim();
      if (!allDay && zone.isEmpty) {
        if (mounted) {
          setState(
            () => _message =
                'Defina o fuso da atividade no roteiro antes de enviá-la.',
          );
        }
        return;
      }
      final start = allDay
          ? parseCivilDate(a.day)
          : await const TravelBridge().resolve(a.day, a.minute!, zone);
      if (start == null) throw const FormatException();
      final end = start.add(
        allDay ? const Duration(days: 1) : Duration(minutes: a.duration ?? 60),
      );
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Abrir evento na agenda?'),
          content: Text(
            'Serão enviados título, dia e horário de "${a.title}". '
            '${!allDay && a.duration == null ? 'Duração sugerida: 1 hora, editável na agenda. ' : ''}'
            '${_opened.contains(a.id) ? 'Este item já foi aberto nesta sessão. Confira se já existe na agenda para evitar duplicatas. ' : ''}'
            'Você escolhe a agenda (inclusive Google, se disponível) e confirma o salvamento. Não há sincronização automática.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Abrir agenda'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      await _channel.invokeMethod<bool>('calendar', {
        'title': a.title,
        'start': start.millisecondsSinceEpoch,
        'end': end.millisecondsSinceEpoch,
        'allDay': allDay,
      });
      if (mounted) {
        setState(() {
          if (a.id != null) _opened.add(a.id!);
          _message = 'Editor da agenda aberto. O aplicativo externo confirma se o evento foi salvo.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Agenda indisponível ou horário inválido. Nenhum salvamento foi confirmado.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Integrações')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Agenda do Android / Google Agenda',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (widget.store is TripStore)
            FilledButton.tonal(
              onPressed: _busy
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CalendarSyncPage(
                          trips: widget.trips,
                          store: widget.store,
                          tripStore: widget.store as TripStore,
                        ),
                      ),
                    ),
              child: const Text('Sincronizar Google Agenda'),
            ),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => MiauIntegrationPage(trips: widget.trips),
                    ),
                  ),
            child: const Text('Outros Miau Apps'),
          ),
          const Text(
            'Ou abra um evento por vez no editor de uma agenda instalada. Este atalho manual não exige acesso de leitura.',
          ),
          DropdownButton<int>(
            isExpanded: true,
            itemHeight: null,
            value: _trip,
            hint: const Text('Escolher viagem'),
            items: [
              for (final t in widget.trips.where((t) => t.id != null))
                DropdownMenuItem(value: t.id, child: Text(t.title)),
            ],
            onChanged: _busy ? null : _load,
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
          for (final a in _activities)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(a.title),
                    Text('${formatDate(a.day)} · ${formatClock(a.minute)}'),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _send(a),
                      child: Text(
                        _opened.contains(a.id)
                            ? 'Abrir novamente (confira duplicatas)'
                            : 'Abrir na agenda',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const Divider(),
          const Text('Miau Duo, Carro, Remédios e Miauboxd'),
          const Text(
            'Importação direta indisponível: não foi confirmado um contrato de recebimento de viagens nesses aplicativos. Nenhum dado será enviado por links de login ou conexão.',
          ),
        ],
      ),
    ),
  );
}

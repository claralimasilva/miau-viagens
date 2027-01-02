import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'miau_glyph.dart';

import 'package:flutter/services.dart' show PlatformException;
import 'package:crypto/crypto.dart';

import 'reservations.dart';
import 'linked_reminders.dart';
import 'trips.dart';
import 'travel_bridge.dart';
import 'travel_mode.dart';
import 'travel_reminder_page.dart';
import 'vault_bridge.dart';

class ReservationsPage extends StatefulWidget {
  const ReservationsPage({
    super.key,
    required this.trip,
    required this.store,
    this.bridge = const AndroidVaultBridge(),
    this.travelDay,
    this.travelZone,
  });

  final Trip trip;
  final ReservationStore store;
  final VaultBridge bridge;
  final String? travelDay;
  final String? travelZone;

  @override
  State<ReservationsPage> createState() => _ReservationsPageState();
}

class _ReservationsPageState extends State<ReservationsPage>
    with WidgetsBindingObserver {
  bool _secure = false;
  bool _unlocked = false;
  bool _authenticating = false;
  bool _promptOpen = false;
  bool _picking = false;
  bool _busy = false;
  bool _allowPop = false;
  int _epoch = 0;
  Timer? _timer;
  String? _error;
  List<Reservation> _records = [];
  Map<String, String> _recordDigests = {};
  ReservationKind? _filter;
  String? _selectedId;
  Reservation? _editRecord;
  bool _editing = false;
  List<VaultAttachment> _attachments = [];
  int _usage = 0;
  String? _previewId;
  ui.Image? _image;
  int _page = 0;
  int _pages = 1;
  String? _previewPassword;
  String? _passwordId;
  int _passwordPage = 0;
  String? _attachmentForm;

  int get _tripId => widget.trip.id!;
  Reservation? get _selected =>
      _records.where((r) => r.id == _selectedId).firstOrNull;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_enableProtection());
  }

  Future<void> _enableProtection() async {
    try {
      await widget.bridge.secure(true);
      if (mounted) {
        setState(() {
          _secure = true;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Proteção indisponível neste aparelho.');
      }
    }
  }

  void _disposeImage() {
    _image?.dispose();
    _image = null;
    _previewId = null;
    _page = 0;
    _pages = 1;
    _previewPassword = null;
    _passwordId = null;
    _passwordPage = 0;
    _attachmentForm = null;
  }

  void _clearSensitive() {
    _epoch++;
    _timer?.cancel();
    _unlocked = false;
    _records = [];
    _recordDigests = {};
    _selectedId = null;
    _editRecord = null;
    _editing = false;
    _attachments = [];
    _usage = 0;
    _filter = null;
    _disposeImage();
  }

  Future<void> _lock({String? message}) async {
    if (mounted) {
      setState(() {
        _clearSensitive();
        _busy = false;
        _error = message;
      });
    }
    try {
      await widget.bridge.lock();
    } catch (_) {
      // UI remains locked even if the platform bridge is unavailable.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (!_promptOpen) {
        unawaited(_lock());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _disposeImage();
    _records = [];
    _recordDigests = {};
    _editRecord = null;
    unawaited(_endProtection());
    super.dispose();
  }

  Future<void> _endProtection() async {
    try {
      await widget.bridge.lock();
      await widget.bridge.secure(false);
    } catch (_) {
      // No plaintext is retained by the route.
    }
  }

  Future<bool> _foreground() async {
    // Older Android credential activities may deliver their result before
    // Flutter receives the resumed lifecycle event.
    for (var i = 0; i < 10; i++) {
      if (!mounted) return false;
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<bool> _unlock() async {
    if (!_secure || _authenticating || !mounted) return false;
    setState(() {
      _authenticating = true;
      _error = null;
    });
    try {
      final encrypted = await widget.store.listReservations(_tripId);
      if (!mounted || !await _foreground()) return false;
      _promptOpen = true;
      final bool accepted;
      try {
        accepted = await widget.bridge.unlock(hasRecords: encrypted.isNotEmpty);
      } finally {
        _promptOpen = false;
      }
      if (!accepted || !await _foreground() || !mounted) {
        await _lock(message: 'Cofre bloqueado. Confirme o bloqueio de tela.');
        return false;
      }
      final token = ++_epoch;
      final records = <Reservation>[];
      for (final item in encrypted) {
        final plain = await widget.bridge.open(
          reservationScope(_tripId, item.id),
          item.bytes,
        );
        try {
          final decoded = jsonDecode(utf8.decode(plain)) as Map;
          final record = Reservation.fromJson(
            item.id,
            Map<String, dynamic>.from(decoded),
          );
          if (record.validate() != null) throw const FormatException();
          records.add(record);
        } finally {
          plain.fillRange(0, plain.length, 0);
        }
      }
      final usage = await widget.store.vaultUsage(_tripId);
      if (!mounted || token != _epoch || !await _foreground()) {
        await _lock();
        return false;
      }
      records.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
      setState(() {
        _records = records;
        _recordDigests = {
          for (final item in encrypted)
            item.id: sha256.convert(item.bytes).toString(),
        };
        _usage = usage;
        _unlocked = true;
      });
      _timer?.cancel();
      // The native session also expires and the Keystore requires authentication.
      _timer = Timer(const Duration(seconds: 180), () {
        unawaited(_lock(message: 'Sessão protegida expirada.'));
      });
      return true;
    } catch (_) {
      await _lock(
        message:
            'Não foi possível abrir o cofre. Os dados foram preservados. '
            'Verifique o bloqueio de tela do Android.',
      );
      return false;
    } finally {
      if (mounted) setState(() => _authenticating = false);
    }
  }

  Future<void> _select(Reservation record) async {
    if (!_unlocked || _busy) return;
    final token = _epoch;
    setState(() {
      _busy = true;
      _error = null;
      _disposeImage();
      _selectedId = record.id;
      _attachments = [];
    });
    try {
      final attachments = await widget.store.listAttachments(
        _tripId,
        record.id,
      );
      if (mounted && token == _epoch) {
        setState(() => _attachments = attachments);
      }
    } catch (_) {
      if (mounted && token == _epoch) {
        setState(() => _error = 'Não foi possível abrir a lista de anexos.');
      }
    } finally {
      if (mounted && token == _epoch) setState(() => _busy = false);
    }
  }

  void _startEditor([Reservation? record]) {
    if (!_unlocked || _busy) return;
    setState(() {
      _error = null;
      _editRecord = record;
      _editing = true;
      _disposeImage();
    });
  }

  Future<void> _save(Reservation record) async {
    if (!_unlocked || _busy) return;
    final token = _epoch;
    final editing = _editRecord != null;
    setState(() {
      _busy = true;
      _error = null;
    });
    final plain = Uint8List.fromList(utf8.encode(jsonEncode(record.toJson())));
    try {
      final envelope = await widget.bridge.seal(
        reservationScope(_tripId, record.id),
        plain,
      );
      if (!mounted || token != _epoch) return;
      final Object store = widget.store;
      final protected = VaultEnvelope(record.id, envelope);
      if (store is LinkedReminderStore) {
        final timing = ProtectedReminderTiming(
          record.id,
          record.start,
          record.expiry,
          record.status == ReservationStatus.cancelled,
        );
        Future<void> commit() async {
          if (!mounted || token != _epoch) throw StateError('Cofre expirado');
          await store.saveProtectedReservation(
            _tripId,
            protected,
            timing,
            editing: editing,
          );
        }

        final old = _editRecord;
        if (old != null &&
            (old.start != record.start ||
                old.expiry != record.expiry ||
                old.status != record.status)) {
          await LinkedReminderCoordinator(store, const TravelBridge()).change(
            _tripId,
            (link) =>
                link.category != ReminderCategory.itinerary &&
                link.sourceId == record.id,
            commit,
          );
        } else {
          await commit();
        }
      } else {
        await widget.store.saveReservation(
          _tripId,
          protected,
          editing: editing,
        );
      }
      if (!mounted || token != _epoch) return;
      setState(() {
        _records =
            [
              for (final item in _records)
                if (item.id != record.id) item,
              record,
            ]..sort(
              (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            );
        _recordDigests[record.id] = sha256.convert(envelope).toString();
        _editing = false;
        _editRecord = null;
        _busy = false;
      });
      await _select(record);
    } catch (_) {
      if (mounted && token == _epoch) {
        setState(
          () => _error = 'Não foi possível salvar. Os campos foram mantidos enquanto o cofre estiver aberto.',
        );
      }
    } finally {
      plain.fillRange(0, plain.length, 0);
      if (mounted && token == _epoch) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _deleteRecord(Reservation record) async {
    final token = _epoch;
    if (!await _confirm(
          'Excluir registro?',
          'A reserva e seus anexos serão removidos deste aparelho.',
          'Excluir',
        ) ||
        !mounted ||
        token != _epoch ||
        _busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      final coordinator = linkedReminderCoordinator(
        widget.store,
        const TravelBridge(),
      );
      Future<void> commit() async {
        if (!mounted || token != _epoch) throw StateError('Cofre expirado');
        await widget.store.deleteReservation(_tripId, record.id);
      }

      if (coordinator != null) {
        await coordinator.change(
          _tripId,
          (link) =>
              link.category != ReminderCategory.itinerary &&
              link.sourceId == record.id,
          commit,
        );
      } else {
        await commit();
      }
      final usage = await widget.store.vaultUsage(_tripId);
      if (mounted && token == _epoch) {
        setState(() {
          _records.removeWhere((r) => r.id == record.id);
          _recordDigests.remove(record.id);
          _selectedId = null;
          _attachments = [];
          _usage = usage;
        });
      }
    } catch (_) {
      if (mounted && token == _epoch) {
        setState(() => _error = 'Não foi possível excluir o registro.');
      }
    } finally {
      if (mounted && token == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _deleteAttachment(
    Reservation record,
    VaultAttachment attachment,
  ) async {
    final token = _epoch;
    if (!await _confirm(
          'Excluir anexo?',
          'O arquivo original não será alterado.',
          'Excluir',
        ) ||
        !mounted ||
        token != _epoch ||
        _busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.store.deleteAttachment(_tripId, record.id, attachment.id);
      final usage = await widget.store.vaultUsage(_tripId);
      if (mounted && token == _epoch) {
        setState(() {
          _attachments.removeWhere((a) => a.id == attachment.id);
          _usage = usage;
          _disposeImage();
        });
      }
    } catch (_) {
      if (mounted && token == _epoch) {
        setState(() => _error = 'Não foi possível excluir o anexo.');
      }
    } finally {
      if (mounted && token == _epoch) setState(() => _busy = false);
    }
  }

  int _remainingAttachmentBytes() {
    if (_attachments.length >= 50) return 0;
    return (vaultLimit - _usage - encryptionOverhead)
        .clamp(0, documentLimit)
        .toInt();
  }

  bool _canAddAttachment() {
    if (_busy || _picking || !_unlocked) return false;
    if (_remainingAttachmentBytes() < 9) {
      setState(
        () => _error =
            'Limite de anexos atingido. Remova um arquivo antes de importar.',
      );
      return false;
    }
    return true;
  }

  Future<void> _saveAttachmentBytes(
    String recordId,
    Uint8List bytes,
    int token,
  ) async {
    if (!mounted || !_unlocked || token != _epoch) return;
    final current = _records.where((r) => r.id == recordId).firstOrNull;
    if (current == null) throw StateError('Registro ausente');
    final id = vaultId();
    final encrypted = await widget.bridge.seal(
      attachmentScope(_tripId, recordId, id),
      bytes,
    );
    if (!mounted || !_unlocked || token != _epoch) return;
    await widget.store.saveAttachment(
      _tripId,
      recordId,
      VaultEnvelope(id, encrypted),
    );
    final usage = await widget.store.vaultUsage(_tripId);
    if (mounted && token == _epoch && _unlocked) {
      setState(() {
        _usage = usage;
        _busy = false;
        _attachmentForm = null;
      });
      await _select(current);
    }
  }

  Future<void> _pickAttachment(Reservation record, {bool scan = false}) async {
    if (!_canAddAttachment()) return;
    final remaining = _remainingAttachmentBytes();
    final recordId = record.id;
    setState(() => _picking = true);
    Uint8List? bytes;
    String? scanned;
    try {
      // External picker/camera only while locked. Reauthenticate before saving.
      await _lock();
      if (scan) {
        scanned = await widget.bridge.scanQr();
        if (!mounted) return;
        if (scanned == null) {
          setState(() => _error = 'Leitura cancelada ou câmera indisponível.');
          return;
        }
      } else {
        bytes = await widget.bridge.pick();
        if (!mounted || bytes == null) return;
      }
      if (!mounted || !await _foreground() || !await _unlock() || !mounted) {
        return;
      }
      final token = _epoch;
      setState(() => _busy = true);
      if (scanned != null) {
        bytes = await widget.bridge.generateQr(scanned, remaining);
      }
      if (bytes == null) return;
      if (bytes.length > remaining || bytes.length > documentLimit) {
        if (mounted && token == _epoch) {
          setState(
            () => _error = 'O arquivo excede o limite individual ou o espaço restante. O original foi mantido.',
          );
        }
        return;
      }
      await _saveAttachmentBytes(recordId, bytes, token);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = scan
              ? 'Não foi possível ler ou salvar o QR. Confira a permissão da câmera e o tamanho do código.'
              : 'Não foi possível importar. Use PDF, JPEG ou PNG; o original foi preservado.',
        );
      }
    } finally {
      if (bytes != null) bytes.fillRange(0, bytes.length, 0);
      if (mounted) {
        setState(() {
          _picking = false;
          _busy = false;
        });
      }
    }
  }

  Future<void> _createAttachment(
    Reservation record,
    String value, {
    required bool url,
  }) async {
    if (!_canAddAttachment()) return;
    final token = _epoch;
    final maximum = _remainingAttachmentBytes();
    setState(() {
      _busy = true;
      _error = null;
    });
    Uint8List? bytes;
    try {
      bytes = url
          ? await widget.bridge.importUrl(value, maximum)
          : await widget.bridge.generateQr(value, maximum);
      if (!mounted || token != _epoch || !_unlocked) return;
      if (bytes.length > maximum || bytes.length > documentLimit) {
        throw const FormatException();
      }
      await _saveAttachmentBytes(record.id, bytes, token);
    } catch (_) {
      if (mounted && token == _epoch) {
        setState(
          () => _error = url
              ? 'Não foi possível importar. Use um link HTTPS direto e público para PDF, JPEG ou PNG, dentro do limite.'
              : 'Não foi possível gerar o QR. Use até 1024 bytes de texto.',
        );
      }
    } finally {
      if (bytes != null) bytes.fillRange(0, bytes.length, 0);
      if (mounted && token == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _preview(
    Reservation record,
    String id,
    int page, {
    String? password,
  }) async {
    if (!_unlocked || _busy) return;
    final token = _epoch;
    final suppliedPassword =
        password ?? (id == _previewId ? _previewPassword : null);
    setState(() {
      _busy = true;
      _error = null;
      _attachmentForm = null;
    });
    Uint8List? pixels;
    ui.Codec? codec;
    ui.Image? image;
    try {
      final envelope = await widget.store.readAttachment(
        _tripId,
        record.id,
        id,
      );
      if (!mounted || token != _epoch || !_unlocked) return;
      final result = await widget.bridge.preview(
        attachmentScope(_tripId, record.id, id),
        envelope,
        page,
        password: suppliedPassword,
      );
      pixels = result.bytes;
      codec = await ui.instantiateImageCodec(pixels);
      final frame = await codec.getNextFrame();
      image = frame.image;
      if (!mounted || token != _epoch) return;
      setState(() {
        _image?.dispose();
        _image = image;
        image = null;
        _previewId = id;
        _page = page;
        _pages = result.pages;
        _previewPassword = suppliedPassword;
        _passwordId = null;
      });
    } on PlatformException catch (failure) {
      if (mounted && token == _epoch) {
        setState(() {
          _previewPassword = null;
          if (failure.code == 'pdf_password_required' ||
              failure.code == 'pdf_password_rejected') {
            _passwordId = id;
            _passwordPage = page;
            _error = failure.code == 'pdf_password_rejected'
                ? 'Senha incorreta ou proteção PDF não compatível.'
                : 'Este PDF exige uma senha.';
          } else {
            _passwordId = null;
            _error = failure.code == 'pdf_password_unsupported'
                ? 'PDF com senha requer Android 15 ou superior. O arquivo foi preservado.'
                : 'Não foi possível abrir esta página. Desbloqueie novamente se necessário.';
          }
        });
      }
    } catch (_) {
      if (mounted && token == _epoch) {
        setState(
          () => _error = 'Não foi possível abrir esta página. Desbloqueie novamente se necessário.',
        );
      }
    } finally {
      image?.dispose();
      codec?.dispose();
      if (pixels != null) pixels.fillRange(0, pixels.length, 0);
      if (mounted && token == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _back() async {
    if (_busy || _authenticating || _picking) return;
    if (_attachmentForm != null || _passwordId != null) {
      setState(() {
        _attachmentForm = null;
        _passwordId = null;
        _previewPassword = null;
        _error = null;
      });
      return;
    }
    if (_editing && _unlocked) {
      final token = _epoch;
      final confirmed = await _confirm(
        'Sair da edição?',
        'Alterações não salvas serão descartadas.',
        'Sair',
      );
      if (confirmed && mounted && token == _epoch) {
        setState(() {
          _editing = false;
          _editRecord = null;
        });
      }
      return;
    }
    if (_previewId != null) {
      setState(_disposeImage);
      return;
    }
    if (_selectedId != null) {
      setState(() {
        _selectedId = null;
        _attachments = [];
      });
      return;
    }
    await _lock();
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  String _mib(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(2);

  Widget _locked() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const MiauGlyph('lock', size: 48),
      const SizedBox(height: 12),
      Text('Cofre protegido', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: _authenticating || _picking
            ? null
            : _secure
            ? _unlock
            : _enableProtection,
        child: Text(_secure ? 'Desbloquear cofre' : 'Tentar ativar proteção'),
      ),
      const SizedBox(height: 12),
      const Text(
        'Reservas e documentos são criptografados no aparelho. Use a biometria ou o bloqueio de tela do Android. O cofre fecha ao sair ou expirar a sessão.',
      ),
      if (_picking) const Text('Aguardando seleção, câmera ou autenticação…'),
    ],
  );

  Widget _list() {
    final day = widget.travelDay;
    final visible = _records
        .where((r) => _filter == null || r.kind == _filter)
        .toList();
    if (day != null) {
      visible.sort((a, b) {
        int rank(Reservation r) {
          if (r.status == ReservationStatus.cancelled) return 3;
          if (r.start != null &&
              r.start!.compareTo(day) <= 0 &&
              (r.end ?? r.start!).compareTo(day) >= 0) {
            return 0;
          }
          if (r.start != null && r.start!.compareTo(day) > 0) return 1;
          return 2;
        }

        final byRank = rank(a).compareTo(rank(b));
        return byRank == 0
            ? (a.start ?? '9999').compareTo(b.start ?? '9999')
            : byRank;
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton(
          onPressed: _busy ? null : () => _startEditor(),
          child: const Text('Nova reserva ou documento'),
        ),
        const SizedBox(height: 8),
        Text('Anexos: ${_mib(_usage)} de ${_mib(vaultLimit)} MiB usados'),
        const SizedBox(height: 12),
        DropdownButton<ReservationKind?>(
          isExpanded: true,
          itemHeight: null,
          value: _filter,
          items: [
            const DropdownMenuItem<ReservationKind?>(
              value: null,
              child: Text('Todos os tipos'),
            ),
            for (final kind in ReservationKind.values)
              DropdownMenuItem<ReservationKind?>(
                value: kind,
                child: Text(kind.label),
              ),
          ],
          onChanged: _busy ? null : (value) => setState(() => _filter = value),
        ),
        if (day != null)
          Text(
            'Modo viagem · ${formatDate(day)}. Reservas do dia e futuras aparecem primeiro.',
          ),
        if (visible.isEmpty)
          const Text('Nenhuma reserva ou documento neste filtro.'),
        for (final item in visible) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    item.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('${item.kind.label} · ${item.status.label}'),
                  if (item.start != null) Text(formatDate(item.start)),
                  if (expiryNotice(item, DateTime.now())
                      case final String notice)
                    Text(
                      notice,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _select(item),
                    child: const Text('Abrir registro'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Future<void> _scheduleProtectedReminder(
    Reservation record,
    ReminderCategory category,
  ) async {
    if (_busy || !_unlocked || record.status == ReservationStatus.cancelled) {
      return;
    }
    final date = category == ReminderCategory.documents
        ? record.expiry
        : record.start;
    final digest = _recordDigests[record.id];
    final Object store = widget.store;
    if (date == null || digest == null || store is! LinkedReminderStore) return;
    // Keep only the date and opaque ciphertext digest from the authenticated
    // record; no title, code, document contents or plaintext behind this form.
    final source = LinkedReminderSource(
      tripId: _tripId,
      category: category,
      id: record.id,
      day: date,
      protectedDigest: digest,
    );
    await _lock();
    if (!mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TravelReminderEditor(
          tripId: _tripId,
          bridge: const TravelBridge(),
          defaultZone: widget.travelZone,
          linkedStore: store,
          source: source,
          defaultLead: category == ReminderCategory.documents ? 43200 : 1440,
        ),
      ),
    );
  }

  Widget _detail(Reservation record) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(record.title, style: Theme.of(context).textTheme.headlineSmall),
      Text('${record.kind.label} · ${record.status.label}'),
      if (record.provider.isNotEmpty) Text('Empresa/local: ${record.provider}'),
      if (record.code.isNotEmpty) Text('Código/número: ${record.code}'),
      if (record.start != null) Text('Início: ${formatDate(record.start)}'),
      if (record.end != null) Text('Fim: ${formatDate(record.end)}'),
      if (record.expiry != null) Text('Validade: ${formatDate(record.expiry)}'),
      if (expiryNotice(record, DateTime.now()) case final String notice)
        Text(
          notice,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (widget.store is LinkedReminderStore &&
          record.start != null &&
          record.status != ReservationStatus.cancelled)
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _scheduleProtectedReminder(
                  record,
                  ReminderCategory.reservations,
                ),
          child: const Text('Lembrar da reserva'),
        ),
      if (widget.store is LinkedReminderStore &&
          record.expiry != null &&
          record.status != ReservationStatus.cancelled)
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _scheduleProtectedReminder(
                  record,
                  ReminderCategory.documents,
                ),
          child: const Text('Lembrar do vencimento'),
        ),
      if (record.contact.isNotEmpty) Text('Contato: ${record.contact}'),
      if (record.notes.isNotEmpty) Text(record.notes),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: _busy ? null : () => _pickAttachment(record),
        child: const Text('Adicionar PDF ou imagem'),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _attachmentForm = 'url';
                    _passwordId = null;
                    _error = null;
                  }),
            child: const Text('Importar por URL'),
          ),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _attachmentForm = 'qr';
                    _passwordId = null;
                    _error = null;
                  }),
            child: const Text('Gerar QR'),
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => _pickAttachment(record, scan: true),
            child: const Text('Escanear e salvar QR'),
          ),
        ],
      ),
      if (_attachmentForm != null)
        _VaultInput(
          key: ValueKey(_attachmentForm),
          label: _attachmentForm == 'url'
              ? 'Link HTTPS direto'
              : 'Conteúdo do QR',
          action: _attachmentForm == 'url'
              ? 'Baixar e salvar'
              : 'Gerar e salvar',
          initial: _attachmentForm == 'qr' ? record.code : '',
          hint: _attachmentForm == 'url'
              ? 'O site de origem receberá a solicitação de download. Nenhuma senha do cofre será enviada.'
              : 'Código salvo como imagem criptografada, sem abrir links. Até 1024 bytes de texto.',
          error: _error,
          busy: _busy,
          onSubmit: (value) =>
              _createAttachment(record, value, url: _attachmentForm == 'url'),
          onCancel: () => setState(() {
            _attachmentForm = null;
            _error = null;
          }),
        ),
      if (_passwordId != null) _passwordInput(record),
      const SizedBox(height: 12),
      Text('Anexos protegidos', style: Theme.of(context).textTheme.titleMedium),
      Text(
        'Até 8 MiB por arquivo e 24 MiB por viagem. Usado: ${_mib(_usage)} MiB.',
      ),
      const SizedBox(height: 8),
      if (_attachments.isEmpty) const Text('Nenhum anexo neste registro.'),
      for (var i = 0; i < _attachments.length; i++)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Anexo ${i + 1} · ${_mib(_attachments[i].size)} MiB'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _preview(record, _attachments[i].id, 0),
                      child: const Text('Abrir offline'),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _deleteAttachment(record, _attachments[i]),
                      child: const Text('Excluir'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed: _busy ? null : () => _startEditor(record),
        child: const Text('Editar registro'),
      ),
      TextButton(
        onPressed: _busy ? null : () => _deleteRecord(record),
        child: const Text('Excluir registro'),
      ),
    ],
  );

  Widget _passwordInput(Reservation record) => _VaultInput(
    key: ValueKey('pdf-password-$_passwordId-$_passwordPage'),
    label: 'Senha do PDF',
    action: 'Abrir PDF',
    secret: true,
    hint: 'A senha não será salva. Ela fica apenas durante a visualização.',
    error: _error,
    busy: _busy,
    onSubmit: (value) =>
        _preview(record, _passwordId!, _passwordPage, password: value),
    onCancel: () => setState(() {
      _passwordId = null;
      _previewPassword = null;
      _error = null;
    }),
  );

  Widget _viewer(Reservation record) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_passwordId != null) _passwordInput(record),
      Text('Página ${_page + 1} de $_pages'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: !_busy && _page > 0
                ? () => _preview(record, _previewId!, _page - 1)
                : null,
            child: const Text('Anterior'),
          ),
          OutlinedButton(
            onPressed: !_busy && _page + 1 < _pages
                ? () => _preview(record, _previewId!, _page + 1)
                : null,
            child: const Text('Próxima'),
          ),
          TextButton(
            onPressed: _busy ? null : () => setState(_disposeImage),
            child: const Text('Fechar anexo'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (_image != null)
        SizedBox(
          height: 400,
          child: InteractiveViewer(
            key: ValueKey('preview-$_previewId-$_page'),
            minScale: 1,
            maxScale: 5,
            child: RawImage(image: _image, fit: BoxFit.contain),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final record = _selected;
    return PopScope<void>(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Reservas e documentos'),
          actions: [
            if (_unlocked)
              IconButton(
                tooltip: 'Bloquear cofre',
                onPressed: () => _lock(),
                icon: const MiauGlyph('lock'),
              ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_busy || _authenticating || _picking)
                const LinearProgressIndicator(),
              if (_error != null &&
                  _attachmentForm == null &&
                  _passwordId == null) ...[
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 8),
              ],
              if (!_unlocked)
                _locked()
              else if (_editing)
                _ReservationEditor(
                  key: ValueKey(_editRecord?.id ?? 'new'),
                  initial: _editRecord,
                  busy: _busy,
                  onSave: _save,
                  onCancel: _back,
                )
              else if (record != null && _previewId != null)
                _viewer(record)
              else if (record != null)
                _detail(record)
              else
                _list(),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReservationEditor extends StatefulWidget {
  const _ReservationEditor({
    super.key,
    required this.initial,
    required this.busy,
    required this.onSave,
    required this.onCancel,
  });

  final Reservation? initial;
  final bool busy;
  final ValueChanged<Reservation> onSave;
  final VoidCallback onCancel;

  @override
  State<_ReservationEditor> createState() => _ReservationEditorState();
}

class _ReservationEditorState extends State<_ReservationEditor> {
  late final _id = widget.initial?.id ?? vaultId();
  late ReservationKind _kind = widget.initial?.kind ?? ReservationKind.flight;
  late ReservationStatus _status =
      widget.initial?.status ?? ReservationStatus.planned;
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _provider = TextEditingController(text: widget.initial?.provider);
  late final _code = TextEditingController(text: widget.initial?.code);
  late final _start = TextEditingController(
    text: widget.initial?.start == null
        ? ''
        : formatDate(widget.initial!.start),
  );
  late final _end = TextEditingController(
    text: widget.initial?.end == null ? '' : formatDate(widget.initial!.end),
  );
  late final _expiry = TextEditingController(
    text: widget.initial?.expiry == null
        ? ''
        : formatDate(widget.initial!.expiry),
  );
  late final _contact = TextEditingController(text: widget.initial?.contact);
  late final _notes = TextEditingController(text: widget.initial?.notes);
  String? _error;

  @override
  void dispose() {
    for (final field in [
      _title,
      _provider,
      _code,
      _start,
      _end,
      _expiry,
      _contact,
      _notes,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _save() {
    final start = fromBrazilianDate(_start.text);
    final end = fromBrazilianDate(_end.text);
    final expiry = fromBrazilianDate(_expiry.text);
    if ((_start.text.trim().isNotEmpty && start == null) ||
        (_end.text.trim().isNotEmpty && end == null) ||
        (_expiry.text.trim().isNotEmpty && expiry == null)) {
      setState(() => _error = 'Use datas válidas no formato dd/mm/aaaa.');
      return;
    }
    final record = Reservation(
      id: _id,
      kind: _kind,
      title: _title.text.trim(),
      status: _status,
      provider: _provider.text.trim(),
      code: _code.text.trim(),
      start: start,
      end: end,
      expiry: expiry,
      contact: _contact.text.trim(),
      notes: _notes.text.trim(),
    );
    final error = record.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _error = null);
    widget.onSave(record);
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? limit,
    bool date = false,
    bool multiline = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !widget.busy,
      maxLength: limit,
      maxLines: multiline ? 4 : 1,
      keyboardType: date
          ? TextInputType.datetime
          : multiline
          ? TextInputType.multiline
          : TextInputType.text,
      textInputAction: multiline
          ? TextInputAction.newline
          : TextInputAction.next,
      enableSuggestions: false,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: label,
        hintText: date ? 'dd/mm/aaaa' : null,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        widget.initial == null ? 'Novo registro' : 'Editar registro',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const Text(
        'Por segurança, alterações não salvas são descartadas ao bloquear o cofre.',
      ),
      const SizedBox(height: 8),
      DropdownButton<ReservationKind>(
        isExpanded: true,
        itemHeight: null,
        value: _kind,
        items: [
          for (final kind in ReservationKind.values)
            DropdownMenuItem(value: kind, child: Text(kind.label)),
        ],
        onChanged: widget.busy
            ? null
            : (value) {
                if (value != null) setState(() => _kind = value);
              },
      ),
      _field(_title, 'Título', limit: 120),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final status in ReservationStatus.values)
            ChoiceChip(
              label: Text(status.label),
              selected: _status == status,
              onSelected: widget.busy
                  ? null
                  : (_) => setState(() => _status = status),
            ),
        ],
      ),
      const SizedBox(height: 12),
      _field(_provider, 'Empresa, local ou emissor', limit: 200),
      _field(_code, 'Código da reserva ou número do documento', limit: 250),
      _field(_start, 'Data inicial (opcional)', date: true),
      _field(_end, 'Data final (opcional)', date: true),
      _field(_expiry, 'Validade (opcional)', date: true),
      _field(_contact, 'Contato (telefone, e-mail)', limit: 250),
      _field(
        _notes,
        'Observações, horários e endereço',
        limit: 2000,
        multiline: true,
      ),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      FilledButton(
        onPressed: widget.busy ? null : _save,
        child: const Text('Salvar registro'),
      ),
      TextButton(
        onPressed: widget.busy ? null : widget.onCancel,
        child: const Text('Cancelar'),
      ),
    ],
  );
}

class _VaultInput extends StatefulWidget {
  const _VaultInput({
    super.key,
    required this.label,
    required this.action,
    required this.hint,
    required this.busy,
    required this.onSubmit,
    required this.onCancel,
    this.initial = '',
    this.secret = false,
    this.error,
  });
  final String label, action, hint, initial;
  final String? error;
  final bool busy, secret;
  final Future<void> Function(String) onSubmit;
  final VoidCallback onCancel;
  @override
  State<_VaultInput> createState() => _VaultInputState();
}

class _VaultInputState extends State<_VaultInput> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  @override
  void dispose() {
    _controller.clear();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.hint),
        const SizedBox(height: 8),
        TextField(
          controller: _controller,
          obscureText: widget.secret,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          maxLength: widget.secret ? 1024 : 4096,
          enabled: !widget.busy,
          decoration: InputDecoration(
            labelText: widget.label,
            errorText: widget.error,
            errorMaxLines: 5,
          ),
          onChanged: (_) => setState(() {}),
        ),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: widget.busy || _controller.text.isEmpty
                  ? null
                  : () {
                      final value = _controller.text;
                      if (widget.secret) _controller.clear();
                      unawaited(widget.onSubmit(value));
                    },
              child: Text(widget.action),
            ),
            TextButton(
              onPressed: widget.busy ? null : widget.onCancel,
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ],
    ),
  );
}

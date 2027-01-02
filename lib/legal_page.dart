import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';

/// Published documents are deliberately not configured while the texts are
/// undergoing review. A future release must use stable versioned HTTPS URLs
/// and validate all account-dependent services, including background sync.
final class ViagensPublishedLegal {
  const ViagensPublishedLegal({
    required this.documents,
    required this.openDocument,
  });

  final MiauLegalDocuments documents;
  final MiauLegalOpenLink openDocument;
}

/// Device-local records, scoped to the account's opaque verified identifier.
/// This storage neither synchronizes acceptance nor records optional consents.
class ViagensLegalStorage implements MiauLegalStorage {
  ViagensLegalStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static final instance = ViagensLegalStorage();
  final FlutterSecureStorage _storage;
  static final _subject = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  String _key(MiauLegalScope scope) {
    if (scope.appId != 'miau-viagens' || !_subject.hasMatch(scope.accountId)) {
      throw ArgumentError('Escopo legal inválido.');
    }
    return 'viagens-legal-v1:${Uri.encodeComponent(scope.accountId)}';
  }

  @override
  Future<MiauLegalRecord?> read(MiauLegalScope scope) async {
    final raw = await _storage.read(key: _key(scope));
    if (raw == null) return null;
    // Corrupt or unreadable data is a failure, not an invented acceptance.
    return MiauLegalRecord.fromJson(
      Map<String, Object?>.from(jsonDecode(raw) as Map),
    );
  }

  @override
  Future<void> write(MiauLegalScope scope, MiauLegalRecord record) =>
      _storage.write(key: _key(scope), value: jsonEncode(record.toJson()));
}

/// Integration point for the approved release, not an authorization for today's
/// draft. Null verifiedOwner is a visitor; no legal storage is read or written.
/// The caller must obtain the verified owner from the identity provider and
/// separately enforce the approved-version policy before remote operations.
class ViagensAccountLegalGate extends StatelessWidget {
  const ViagensAccountLegalGate({
    super.key,
    required this.published,
    required this.verifiedOwner,
    required this.onUseAsGuest,
    required this.child,
    this.storage,
  });

  final ViagensPublishedLegal published;
  final String? verifiedOwner;
  final VoidCallback onUseAsGuest;
  final Widget child;
  final MiauLegalStorage? storage;

  @override
  Widget build(BuildContext context) => MiauLegalGate(
    scope: verifiedOwner == null
        ? null
        : (appId: 'miau-viagens', accountId: verifiedOwner!),
    documents: published.documents,
    storage: storage ?? ViagensLegalStorage.instance,
    onOpenLink: published.openDocument,
    onUseAsGuest: onUseAsGuest,
    child: child,
  );
}

/// Always readable without logging in, including in guest mode. The draft
/// preview is explicitly marked and never asks for or stores acceptance.
class ViagensLegalSettings extends StatefulWidget {
  const ViagensLegalSettings({super.key, this.published, this.draftLoader});

  final ViagensPublishedLegal? published;

  /// For an explicit review/QA surface only. The release does not bundle
  /// unapproved texts, and cannot mount a draft preview by default.
  final Future<String> Function(bool privacy)? draftLoader;

  @override
  State<ViagensLegalSettings> createState() => _ViagensLegalSettingsState();
}

class _ViagensLegalSettingsState extends State<ViagensLegalSettings> {
  bool _opening = false;
  String? _error;

  Future<void> _open(bool privacy) async {
    if (_opening) return;
    final published = widget.published;
    if (published == null) {
      final loader = widget.draftLoader;
      if (loader == null) return;
      setState(() => _opening = true);
      try {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => ViagensLegalDraftPage(
              privacy: privacy,
              load: () => loader(privacy),
            ),
          ),
        );
      } finally {
        if (mounted) setState(() => _opening = false);
      }
      return;
    }
    setState(() {
      _opening = true;
      _error = null;
    });
    var opened = false;
    try {
      opened = await published.openDocument(
        privacy ? published.documents.privacyUrl : published.documents.termsUrl,
      );
    } catch (_) {
      // The user can retry without modifying any legal record.
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _error = opened ? null : 'Não foi possível abrir. Tente novamente.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final published = widget.published;
    if (published == null && widget.draftLoader == null) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Termos e privacidade',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (published == null)
          const Text(
            'Textos em revisão. Consulte os rascunhos; não há registro de aceite nesta etapa.',
          )
        else
          const Text('Consulte os documentos, mesmo sem entrar na Conta Miau.'),
        OutlinedButton(
          onPressed: _opening ? null : () => _open(false),
          child: Text(
            published == null
                ? 'Termos de Uso (rascunho)'
                : 'Termos de Uso · ${published.documents.termsVersion}',
          ),
        ),
        OutlinedButton(
          onPressed: _opening ? null : () => _open(true),
          child: Text(
            published == null
                ? 'Aviso de Privacidade (rascunho)'
                : 'Aviso de Privacidade · ${published.documents.privacyVersion}',
          ),
        ),
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!)),
      ],
    );
  }
}

class ViagensLegalDraftPage extends StatefulWidget {
  const ViagensLegalDraftPage({
    super.key,
    required this.privacy,
    required this.load,
  });

  final bool privacy;
  final Future<String> Function() load;

  @override
  State<ViagensLegalDraftPage> createState() => _ViagensLegalDraftPageState();
}

class _ViagensLegalDraftPageState extends State<ViagensLegalDraftPage> {
  late Future<String> _text = _read();

  Future<String> _read() => widget.load();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.privacy ? 'Aviso de Privacidade' : 'Termos de Uso'),
    ),
    body: SafeArea(
      child: FutureBuilder<String>(
        future: _text,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Não foi possível carregar o rascunho.'),
                  OutlinedButton(
                    onPressed: () => setState(() => _text = _read()),
                    child: const Text('Tentar novamente'),
                  ),
                ],
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Rascunho para revisão. Este documento ainda não está vigente.',
              ),
              const SizedBox(height: 16),
              for (final line in snapshot.data!.split('\n'))
                if (line.startsWith('# ') || line.startsWith('## '))
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 6),
                    child: Semantics(
                      header: true,
                      child: Text(
                        line.startsWith('## ')
                            ? line.substring(3)
                            : line.substring(2),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  )
                else if (line.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SelectableText(line),
                  ),
            ],
          );
        },
      ),
    ),
  );
}

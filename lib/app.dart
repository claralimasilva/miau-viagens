import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';

import 'app_update.dart';
import 'preferences.dart';

const _labels = ['Início', 'Viagens', 'Explorar', 'Diário', 'Ajustes'];
// Phosphor Regular 2.1.0 glyphs (MIT, see assets/fonts/PHOSPHOR-LICENSE.txt).
// Use native IconData: Flutter 3.50 makes IconData final and the older
// phosphor_flutter wrapper can no longer subclass it.
const _icons = [
  IconData(0xe2c2, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe002, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe316, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe0e6, fontFamily: 'PhosphorRegularViagens'),
  IconData(0xe270, fontFamily: 'PhosphorRegularViagens'),
];

class ViagensApp extends StatefulWidget {
  const ViagensApp({super.key, required this.store, required this.initial});

  final PreferenceStore store;
  final Preferences initial;

  @override
  State<ViagensApp> createState() => _ViagensAppState();
}

class _ViagensAppState extends State<ViagensApp> {
  late Preferences _preferences = widget.initial;
  bool _saving = false;
  String? _error;

  Future<void> _save(Preferences next) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.save(next);
      if (!mounted) return;
      setState(() => _preferences = next);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Não foi possível salvar. A escolha anterior foi mantida.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MiauPalette.values.firstWhere(
      (value) => value.name == _preferences.palette,
      orElse: () => MiauPalette.original,
    );
    final mode = switch (_preferences.appearance) {
      Appearance.automatic => ThemeMode.system,
      Appearance.day => ThemeMode.light,
      Appearance.night => ThemeMode.dark,
    };
    return MaterialApp(
      title: 'Miau Viagens',
      debugShowCheckedModeBanner: false,
      theme: miauTheme(Brightness.light, palette: palette),
      darkTheme: miauTheme(Brightness.dark, palette: palette),
      themeMode: mode,
      home: !_preferences.welcomed
          ? _welcome()
          : UpdateNotice(
              child: _Shell(
                preferences: _preferences,
                palette: palette,
                saving: _saving,
                error: _error,
                onChange: _save,
              ),
            ),
    );
  }

  Widget _welcome() {
    return MiauWelcome(
      title: 'Miau Viagens',
      description:
          'Planeje suas aventuras e guarde memórias. Comece sem conta.'
          '${_error == null ? '' : '\n\n$_error'}',
      brand: const _Nana(size: 144),
      busy: _saving,
      primaryAction: MiauWelcomeAction(
        label: 'Começar como visitante',
        onPressed: () => _save(_preferences.copyWith(welcomed: true)),
      ),
    );
  }
}

class _Nana extends StatelessWidget {
  const _Nana({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/nana_viajante.svg',
      width: size,
      height: size,
      excludeFromSemantics: true,
    );
  }
}

class _Shell extends StatelessWidget {
  const _Shell({
    required this.preferences,
    required this.palette,
    required this.saving,
    required this.error,
    required this.onChange,
  });

  final Preferences preferences;
  final MiauPalette palette;
  final bool saving;
  final String? error;
  final ValueChanged<Preferences> onChange;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_labels[preferences.tab])),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (saving)
              const LinearProgressIndicator(semanticsLabel: 'Salvando'),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: IndexedStack(
                index: preferences.tab,
                children: [
                  _Page(
                    key: const PageStorageKey('home'),
                    children: [
                      const _Nana(size: 104),
                      Text(
                        'Próxima aventura',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const Text(
                        'Nenhuma viagem cadastrada. O painel será preenchido '
                        'com as suas viagens, sem dados de exemplo.',
                      ),
                      OutlinedButton(
                        onPressed: saving
                            ? null
                            : () => onChange(preferences.copyWith(tab: 1)),
                        child: const Text('Minhas viagens'),
                      ),
                    ],
                  ),
                  const _Page(
                    key: PageStorageKey('trips'),
                    children: [
                      _Empty(
                        title: 'Nenhuma viagem cadastrada',
                        description: 'O cadastro de viagens será disponibilizado no Batch 2.',
                      ),
                    ],
                  ),
                  const _Page(
                    key: PageStorageKey('explore'),
                    children: [
                      _Empty(
                        title: 'Nenhum lugar salvo',
                        description: 'Mapas e favoritos serão disponibilizados no Batch 7.',
                      ),
                    ],
                  ),
                  const _Page(
                    key: PageStorageKey('diary'),
                    children: [
                      _Empty(
                        title: 'Nenhuma memória registrada',
                        description:
                            'O diário será disponibilizado no Batch 9.',
                      ),
                    ],
                  ),
                  _Settings(
                    preferences: preferences,
                    palette: palette,
                    saving: saving,
                    onChange: onChange,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _Footer(
        selected: preferences.tab,
        enabled: !saving,
        onSelect: (tab) => onChange(preferences.copyWith(tab: tab)),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ListView(
      primary: false,
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final child in children) ...[
                  child,
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(description),
      ],
    );
  }
}

class _Settings extends StatelessWidget {
  const _Settings({
    required this.preferences,
    required this.palette,
    required this.saving,
    required this.onChange,
  });

  final Preferences preferences;
  final MiauPalette palette;
  final bool saving;
  final ValueChanged<Preferences> onChange;

  @override
  Widget build(BuildContext context) {
    return _Page(
      key: const PageStorageKey('settings'),
      children: [
        Text('Aparência', style: Theme.of(context).textTheme.titleLarge),
        for (final mode in Appearance.values)
          _Choice(
            label: switch (mode) {
              Appearance.automatic => 'Automático',
              Appearance.day => 'Diurno',
              Appearance.night => 'Noturno',
            },
            selected: preferences.appearance == mode,
            onPressed: saving
                ? null
                : () => onChange(preferences.copyWith(appearance: mode)),
          ),
        Text('Paleta', style: Theme.of(context).textTheme.titleLarge),
        for (final value in MiauPalette.values)
          _Choice(
            label: value.label,
            selected: palette == value,
            onPressed: saving
                ? null
                : () => onChange(preferences.copyWith(palette: value.name)),
          ),
        const Divider(),
        const UpdateSettings(),
        const Divider(),
        const Text('Modo visitante · Dados neste aparelho'),
        const Text('Desenvolvido por: Clara Cavalcante'),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(selected ? '$label — selecionado' : label),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.selected,
    required this.enabled,
    required this.onSelect,
  });

  final int selected;
  final bool enabled;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scaled = MediaQuery.textScalerOf(context).scale(12);
            final columns = scaled > 16 || constraints.maxWidth < 380 ? 3 : 5;
            final width = constraints.maxWidth / columns;
            return Wrap(
              alignment: WrapAlignment.center,
              children: [
                for (var index = 0; index < _labels.length; index++)
                  SizedBox(
                    width: width,
                    child: Semantics(
                      selected: selected == index,
                      child: TextButton(
                        key: ValueKey('tab-$index'),
                        onPressed: enabled ? () => onSelect(index) : null,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          foregroundColor: selected == index
                              ? scheme.onPrimaryContainer
                              : scheme.onSurface,
                          backgroundColor: selected == index
                              ? scheme.primaryContainer
                              : null,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(_icons[index], size: 24),
                            const SizedBox(height: 4),
                            Text(
                              _labels[index],
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

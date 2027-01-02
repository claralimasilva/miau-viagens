import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'passport.dart';
import 'passport_atlas.dart';

class PassportTerritoryPage extends StatefulWidget {
  const PassportTerritoryPage({
    super.key,
    required this.stats,
    this.loadAtlas = PassportAtlas.load,
  });
  final PassportStats stats;
  final Future<PassportAtlas> Function() loadAtlas;

  @override
  State<PassportTerritoryPage> createState() => _PassportTerritoryPageState();
}

class _PassportTerritoryPageState extends State<PassportTerritoryPage> {
  late Future<PassportAtlas> _future = widget.loadAtlas();
  String? _country;
  Future<List<TerritoryBoundary>>? _regionFuture;
  final _transform = TransformationController();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _reset() => _transform.value = Matrix4.identity();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Mapa do passaporte')),
    body: SafeArea(
      child: FutureBuilder<PassportAtlas>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Não foi possível abrir o mapa offline. Seus carimbos continuam salvos.',
                ),
                FilledButton(
                  onPressed: () => setState(() => _future = widget.loadAtlas()),
                  child: const Text('Tentar novamente'),
                ),
              ],
            );
          }
          final atlas = snapshot.data;
          if (atlas == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final territories = PassportTerritories(atlas, widget.stats.visits);
          final countries =
              territories.countries
                  .map(atlas.country)
                  .whereType<TerritoryBoundary>()
                  .toList()
                ..sort((a, b) => a.label.compareTo(b.label));
          final selected = _country == null ? null : atlas.country(_country!);
          final sceneCountries = selected == null
              ? atlas.countries
              : [selected];
          final sceneRegions = selected == null
              ? const <TerritoryBoundary>[]
              : atlas.regionsOf(selected.id);
          final matchingPins = territories.pins
              .where((p) => selected == null || p.country == selected.id)
              .toList();
          final pins = matchingPins.take(300).toList();

          final colors = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Seu mapa offline',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                '${territories.countries.length} países/territórios e ${territories.regions.length} estados/regiões reconhecidos neste período.',
              ),
              const Text(
                'Somente carimbos confirmados. Nenhuma localização é inferida.',
              ),
              const SizedBox(height: 12),
              DropdownButton<String?>(
                isExpanded: true,
                itemHeight: null,
                value: _country,
                hint: const Text('Mapa mundial'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Mapa mundial'),
                  ),
                  for (final country in countries)
                    DropdownMenuItem<String?>(
                      value: country.id,
                      child: Text(country.label),
                    ),
                ],
                onChanged: (value) {
                  _reset();
                  setState(() {
                    _country = value;
                    _regionFuture = value == null
                        ? null
                        : atlas.loadRegionBoundaries(value);
                  });
                },
              ),
              if (selected == null)
                const Text(
                  'Escolha um país visitado para ampliar os estados/regiões disponíveis.',
                ),
              if (selected != null && sceneRegions.isEmpty)
                const Text(
                  'O atlas não inclui estados/regiões deste território; os carimbos continuam na lista.',
                ),
              const SizedBox(height: 8),
              FutureBuilder<List<TerritoryBoundary>>(
                key: ValueKey(_country),
                future: _regionFuture,
                builder: (context, regionSnapshot) {
                  final regions =
                      regionSnapshot.data ?? const <TerritoryBoundary>[];
                  final bounds = selected == null
                      ? const Rect.fromLTRB(-180, -90, 180, 90)
                      : _bounds(sceneCountries, regions);
                  return Column(
                    children: [
                      if (regionSnapshot.connectionState ==
                          ConnectionState.waiting)
                        const LinearProgressIndicator(),
                      if (regionSnapshot.hasError)
                        const Text(
                          'Limites regionais indisponíveis. O mapa do país permanece disponível.',
                        ),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: double.infinity,
                          height: 220,
                          child: Semantics(
                            label: 'Mapa offline. Países e estados visitados coloridos; cidades com coordenadas informadas marcadas por pontos.',
                            image: true,
                            child: InteractiveViewer(
                              transformationController: _transform,
                              minScale: 1,
                              maxScale: 16,
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  key: const ValueKey('passport-territory-map'),
                                  painter: PassportTerritoryPainter(
                                    countries: sceneCountries,
                                    regions: regions,
                                    territories: territories,
                                    pins: pins,
                                    bounds: bounds,
                                    ocean: colors.surface,
                                    land: colors.surfaceContainerHighest,
                                    border: colors.outline,
                                    countryColor: colors.primary,
                                    regionColor: colors.tertiary,
                                    pinColor: colors.onSurface,
                                    pinOutline: colors.surface,
                                  ),
                                  size: Size.infinite,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
              TextButton(
                onPressed: _reset,
                child: const Text('Restaurar enquadramento'),
              ),
              const Text('Use dois dedos para ampliar o mapa.'),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  _legend(colors.surfaceContainerHighest, 'Sem carimbo'),
                  _legend(colors.primary, 'País visitado'),
                  _legend(colors.tertiary, 'Estado/região visitado'),
                  _legend(colors.onSurface, 'Cidade com coordenada'),
                ],
              ),
              const SizedBox(height: 12),
              if (matchingPins.length > 300)
                const Text(
                  'Mostrando até 300 cidades. Filtre pelo ano ou escolha um país para reduzir os pontos.',
                ),
              Text(
                '${territories.pins.length} cidades com coordenadas informadas. Sem coordenada, o carimbo colore somente territórios reconhecidos.',
              ),
              if (territories.unmatchedCountries.isNotEmpty)
                _Unmatched(
                  title: 'Países não reconhecidos ou ambíguos',
                  names: territories.unmatchedCountries,
                ),
              if (territories.unmatchedRegions.isNotEmpty)
                _Unmatched(
                  title: 'Estados/regiões sem correspondência no atlas',
                  names: territories.unmatchedRegions,
                ),
              const SizedBox(height: 12),
              const Text(
                'Limites aproximados: Natural Earth 1:50 milhões (domínio público). Estados/regiões disponíveis para 9 países, incluindo todo o Brasil. Não serve para navegação.',
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _legend(Color color, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 15,
        height: 15,
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: Theme.of(context).colorScheme.outline),
        ),
      ),
      const SizedBox(width: 6),
      Flexible(child: Text(label)),
    ],
  );
}

class _Unmatched extends StatelessWidget {
  const _Unmatched({required this.title, required this.names});
  final String title;
  final Set<String> names;

  @override
  Widget build(BuildContext context) {
    final sorted = names.toList()..sort();
    return Card(
      child: ExpansionTile(
        title: Text('$title (${names.length})'),
        subtitle: const Text(
          'Carimbos preservados. Confira os nomes registrados.',
        ),
        children: [
          for (final name in sorted.take(40)) ListTile(title: Text(name)),
          if (sorted.length > 40)
            const ListTile(
              title: Text('Confira os demais carimbos na lista do passaporte.'),
            ),
        ],
      ),
    );
  }
}

Rect _bounds(
  List<TerritoryBoundary> countries,
  List<TerritoryBoundary> regions,
) {
  var left = 180.0, right = -180.0, top = 90.0, bottom = -90.0;
  for (final boundary in [...countries, ...regions]) {
    for (final polygon in boundary.polygons) {
      for (final ring in polygon) {
        for (var i = 0; i < ring.length; i += 2) {
          final x = ring[i] / 1000, y = ring[i + 1] / 1000;
          left = math.min(left, x);
          right = math.max(right, x);
          top = math.min(top, y);
          bottom = math.max(bottom, y);
        }
      }
    }
  }
  final pad = math.max(.2, math.max(right - left, bottom - top) * .08);
  return Rect.fromLTRB(left - pad, top - pad, right + pad, bottom + pad);
}

class PassportTerritoryPainter extends CustomPainter {
  const PassportTerritoryPainter({
    required this.countries,
    required this.regions,
    required this.territories,
    required this.pins,
    required this.bounds,
    required this.ocean,
    required this.land,
    required this.border,
    required this.countryColor,
    required this.regionColor,
    required this.pinColor,
    required this.pinOutline,
  });
  final List<TerritoryBoundary> countries, regions;
  final PassportTerritories territories;
  final List<PassportMapPin> pins;
  final Rect bounds;
  final Color ocean,
      land,
      border,
      countryColor,
      regionColor,
      pinColor,
      pinOutline;

  /// No rendered or persisted coordinate is generated for an absent pin.
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || bounds.isEmpty) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = ocean);
    final scale = math.min(
      size.width / bounds.width,
      size.height / bounds.height,
    );
    final dx = (size.width - bounds.width * scale) / 2;
    final dy = (size.height - bounds.height * scale) / 2;
    Offset project(double lon, double lat) => Offset(
      dx + (lon - bounds.left) * scale,
      dy + (bounds.bottom - lat) * scale,
    );
    final stroke = Paint()
      ..color = border
      ..style = PaintingStyle.stroke
      ..strokeWidth = .45;
    final fill = Paint()..style = PaintingStyle.fill;

    void draw(
      TerritoryBoundary boundary,
      Color color, {
      bool fillShape = true,
    }) {
      final path = Path()..fillType = PathFillType.evenOdd;
      for (final polygon in boundary.polygons) {
        for (final ring in polygon) {
          for (var i = 0; i < ring.length; i += 2) {
            final point = project(ring[i] / 1000, ring[i + 1] / 1000);
            if (i == 0) {
              path.moveTo(point.dx, point.dy);
            } else {
              path.lineTo(point.dx, point.dy);
            }
          }
          path.close();
        }
      }
      if (fillShape) canvas.drawPath(path, fill..color = color);
      canvas.drawPath(path, stroke);
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final country in countries) {
      draw(
        country,
        territories.countries.contains(country.id) ? countryColor : land,
      );
    }
    for (final region in regions) {
      final visited = territories.regions.contains(region.id);
      draw(region, regionColor, fillShape: visited);
    }
    for (final pin in pins) {
      if (!bounds.contains(Offset(pin.point.longitude, pin.point.latitude))) {
        continue;
      }
      final point = project(pin.point.longitude, pin.point.latitude);
      canvas.drawCircle(point, 3.2, Paint()..color = pinOutline);
      canvas.drawCircle(point, 2.2, Paint()..color = pinColor);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PassportTerritoryPainter oldDelegate) =>
      oldDelegate.countries != countries ||
      oldDelegate.regions != regions ||
      oldDelegate.territories != territories ||
      oldDelegate.pins != pins ||
      oldDelegate.bounds != bounds ||
      oldDelegate.ocean != ocean ||
      oldDelegate.land != land ||
      oldDelegate.border != border ||
      oldDelegate.countryColor != countryColor ||
      oldDelegate.regionColor != regionColor ||
      oldDelegate.pinColor != pinColor ||
      oldDelegate.pinOutline != pinOutline;
}

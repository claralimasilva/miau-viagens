import 'dart:math';

import 'trips.dart';

enum BagKind {
  carryOn('Bagagem de mão'),
  checked('Mala despachada'),
  personal('Item pessoal'),
  undecided('A definir');

  const BagKind(this.label);
  final String label;
}

enum PackingCategory {
  clothing('Roupas'),
  hygiene('Higiene'),
  electronics('Eletrônicos'),
  documents('Documentos'),
  health('Saúde'),
  accessories('Acessórios'),
  other('Outros');

  const PackingCategory(this.label);
  final String label;
}

enum TripStyle {
  general('Geral'),
  beach('Praia'),
  city('Cidade'),
  nature('Natureza'),
  business('Trabalho');

  const TripStyle(this.label);
  final String label;
}

enum PackingClimate {
  unknown('Não informado'),
  hot('Quente'),
  cold('Frio'),
  rainy('Chuvoso'),
  mild('Ameno');

  const PackingClimate(this.label);
  final String label;
}

const packingSelf = 'self';
const packingShared = 'shared';

String travelerKey(String name) => 'person:${name.trim()}';

String travelerLabel(String key) => switch (key) {
  packingSelf => 'Você',
  packingShared => 'Compartilhado',
  _ => key.startsWith('person:') ? key.substring(7) : key,
};

bool validTraveler(String key) =>
    key == packingSelf ||
    key == packingShared ||
    (key.startsWith('person:') && key.length > 7 && key.length <= 107);

List<String> packingTravelers(Trip trip) => [
  packingSelf,
  ...trip.companions.map(travelerKey).toSet(),
  packingShared,
];

String packingId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
}

bool validPackingId(String value) => RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

String itemNameKey(String value) =>
    normalizedSearch(value)
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .join(' ');

class PackingItem {
  const PackingItem({
    required this.id,
    required this.name,
    required this.traveler,
    required this.category,
    this.bag = BagKind.undecided,
    this.bagId,
    this.quantity = 1,
    this.packed = 0,
    this.grams,
    this.notes = '',
  });

  final String id;
  final String name;
  final String traveler;
  final PackingCategory category;
  final BagKind bag;
  final String? bagId;
  final int quantity;
  final int packed;
  final int? grams;
  final String notes;

  String get nameKey => '$traveler|${itemNameKey(name)}';
  String get dedupKey => bagId == null ? nameKey : '$nameKey|bag:$bagId';

  PackingItem copyWith({int? packed}) => PackingItem(
    id: id,
    name: name,
    traveler: traveler,
    category: category,
    bag: bag,
    bagId: bagId,
    quantity: quantity,
    packed: packed ?? this.packed,
    grams: grams,
    notes: notes,
  );

  String? validate() {
    if (!validPackingId(id) ||
        name.trim().isEmpty ||
        name.length > 120 ||
        !validTraveler(traveler)) {
      return 'Informe nome e viajante válidos.';
    }
    if (bagId != null &&
        (!validPackingId(bagId!) || bag == BagKind.undecided)) {
      return 'Escolha uma mala válida.';
    }
    if (quantity < 1 || quantity > 999 || packed < 0 || packed > quantity) {
      return 'A quantidade deve estar entre 1 e 999; confira os itens guardados.';
    }
    if (grams != null && (grams! < 1 || grams! > 100000)) {
      return 'Informe o peso unitário de 1 a 100.000 g ou deixe vazio.';
    }
    if (notes.length > 500) return 'Observações muito longas.';
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'traveler': traveler,
    'category': category.name,
    'bag': bag.name,
    if (bagId != null) 'bagId': bagId,
    'quantity': quantity,
    'packed': packed,
    'grams': grams,
    'notes': notes,
  };

  factory PackingItem.fromJson(Map<String, dynamic> json) => PackingItem(
    id: json['id'] as String,
    name: json['name'] as String,
    traveler: json['traveler'] as String,
    category: PackingCategory.values.byName(json['category'] as String),
    bag: BagKind.values.byName(json['bag'] as String),
    bagId: json['bagId'] as String?,
    quantity: json['quantity'] as int,
    packed: json['packed'] as int,
    grams: json['grams'] as int?,
    notes: json['notes'] as String,
  );
}

class PackingTemplate {
  const PackingTemplate(this.id, this.name, this.items);

  final String id;
  final String name;
  final List<PackingItem> items;

  String? validate() {
    if (!validPackingId(id) ||
        name.trim().isEmpty ||
        name.length > 80 ||
        items.isEmpty ||
        items.length > 500) {
      return 'Informe um nome e de 1 a 500 itens para o modelo.';
    }
    if (items.any(
      (item) =>
          item.validate() != null ||
          item.traveler != packingSelf ||
          item.packed != 0 ||
          item.bagId != null,
    )) {
      return 'O modelo contém itens inválidos.';
    }
    if (items.map((item) => itemNameKey(item.name)).toSet().length !=
            items.length ||
        items.map((item) => item.id).toSet().length != items.length) {
      return 'O modelo contém nomes repetidos.';
    }
    return null;
  }
}

class BagAllowance {
  const BagAllowance({
    required this.traveler,
    required this.bag,
    this.id,
    this.name = '',
    this.limitGrams,
    this.emptyGrams = 0,
  });

  final String traveler;
  final BagKind bag;
  final String? id;
  final String name;
  String get label => id == null ? "Sem mala individual" : name;
  bool matches(PackingItem item) =>
      item.traveler == traveler && item.bag == bag && item.bagId == id;
  final int? limitGrams;
  final int emptyGrams;

  bool get valid =>
      validTraveler(traveler) &&
      (id == null
          ? name.isEmpty
          : validPackingId(id!) &&
                name.trim().isNotEmpty &&
                name.length <= 80) &&
      bag != BagKind.undecided &&
      (limitGrams == null || (limitGrams! > 0 && limitGrams! <= 200000)) &&
      emptyGrams >= 0 &&
      emptyGrams <= 100000;
}

class PackingProgress {
  PackingProgress(Iterable<PackingItem> items) {
    for (final item in items) {
      total += item.quantity;
      packed += item.packed;
    }
  }

  int total = 0;
  int packed = 0;
  double? get fraction => total == 0 ? null : packed / total;
}

class BagWeight {
  BagWeight(Iterable<PackingItem> items, {this.allowance}) {
    planned = allowance?.emptyGrams ?? 0;
    packed = allowance?.emptyGrams ?? 0;
    for (final item in items) {
      if (item.grams == null) {
        unknown += item.quantity;
        unknownPacked += item.packed;
      } else {
        planned += item.grams! * item.quantity;
        packed += item.grams! * item.packed;
      }
    }
  }

  final BagAllowance? allowance;
  int planned = 0;
  int packed = 0;
  int unknown = 0;
  int unknownPacked = 0;
  bool get exceeds =>
      allowance?.limitGrams != null && planned > allowance!.limitGrams!;
  bool get complete => unknown == 0;
}

int? tripDays(Trip trip) {
  if (trip.start == null || trip.end == null) return null;
  final start = parseCivilDate(trip.start!);
  final end = parseCivilDate(trip.end!);
  if (start == null || end == null || end.isBefore(start)) return null;
  return end.difference(start).inDays + 1;
}

/// Local suggestions, never a prescription, forecast or airline rule.
/// Clothing assumes a maximum of seven days between laundry opportunities.
List<PackingItem> packingSuggestions(
  Trip trip,
  String traveler,
  TripStyle style,
  PackingClimate climate, {
  int? daysOverride,
}) {
  final days = (daysOverride ?? tripDays(trip) ?? 1).clamp(1, 7).toInt();
  PackingItem item(
    String name,
    PackingCategory category, {
    int quantity = 1,
    BagKind bag = BagKind.undecided,
    String notes = '',
  }) => PackingItem(
    id: packingId(),
    name: name,
    traveler: traveler,
    category: category,
    quantity: quantity,
    bag: bag,
    notes: notes,
  );
  return [
    item('Roupas íntimas', PackingCategory.clothing, quantity: days),
    item('Camisetas ou blusas', PackingCategory.clothing, quantity: days),
    item(
      'Calças ou shorts',
      PackingCategory.clothing,
      quantity: (days + 1) ~/ 2,
    ),
    item('Meias', PackingCategory.clothing, quantity: days),
    item('Pijama', PackingCategory.clothing),
    item('Calçado confortável', PackingCategory.clothing),
    item('Escova de dentes', PackingCategory.hygiene),
    item('Itens de higiene pessoal', PackingCategory.hygiene),
    item('Carregador de celular', PackingCategory.electronics),
    item(
      'Documento de identificação',
      PackingCategory.documents,
      bag: BagKind.personal,
    ),
    if (trip.kind == TripKind.international)
      item(
        'Passaporte, se exigido',
        PackingCategory.documents,
        bag: BagKind.personal,
        notes: 'Confirme os documentos exigidos para seu destino. Não registre números aqui.',
      ),
    item(
      'Medicamentos de uso habitual, se necessário',
      PackingCategory.health,
      notes: 'Confira suas orientações profissionais e regras de transporte. Não registre doses ou condições de saúde.',
    ),
    if (style == TripStyle.beach || climate == PackingClimate.hot) ...[
      item('Protetor solar', PackingCategory.hygiene),
      item('Chapéu ou boné', PackingCategory.accessories),
    ],
    if (style == TripStyle.beach)
      item('Roupa de banho', PackingCategory.clothing),
    if (climate == PackingClimate.cold) ...[
      item('Casaco', PackingCategory.clothing),
      item('Roupas térmicas', PackingCategory.clothing),
    ],
    if (climate == PackingClimate.rainy)
      item('Capa de chuva ou guarda-chuva', PackingCategory.accessories),
    if (style == TripStyle.nature)
      item('Mochila para passeio', PackingCategory.accessories),
    if (style == TripStyle.business) ...[
      item('Roupa para reuniões', PackingCategory.clothing),
      item('Notebook e carregador, se necessário', PackingCategory.electronics),
    ],
  ];
}

List<PackingItem> newPackingItems(
  Iterable<PackingItem> existing,
  Iterable<PackingItem> candidates,
) {
  final seen = existing.map((item) => item.dedupKey).toSet();
  final names = existing.map((item) => item.nameKey).toSet();
  final result = <PackingItem>[];
  for (final item in candidates) {
    if (item.bagId == null && names.contains(item.nameKey)) continue;
    if (!seen.add(item.dedupKey)) continue;
    names.add(item.nameKey);
    result.add(item);
  }
  return result;
}

abstract interface class PackingVolumeStore {
  Future<void> deleteVolume(int tripId, String id);
}

abstract interface class PackingStore {
  Future<List<PackingItem>> listPacking(int tripId);
  Future<void> savePacking(
    int tripId,
    PackingItem item, {
    required bool editing,
  });
  Future<int> importPacking(int tripId, List<PackingItem> items);
  Future<void> deletePacking(int tripId, String id);
  Future<List<BagAllowance>> listAllowances(int tripId);
  Future<void> saveAllowance(int tripId, BagAllowance allowance);
  Future<List<PackingTemplate>> listPackingTemplates();
  Future<void> savePackingTemplate(
    PackingTemplate template, {
    required bool editing,
  });
  Future<void> deletePackingTemplate(String id);
}

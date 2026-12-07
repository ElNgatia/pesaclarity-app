import 'money_markers.dart';

/// The space every install starts with. Its database is the original file,
/// and it also keeps app-wide settings and the list of spaces.
const personalSpaceId = 'personal';

/// Open the app in the space used last. The default.
const openLastSpace = 'last';

/// Ask which space each time the app opens.
const askForSpace = 'ask';

/// The space to open with, given the [choice] of where to open and the
/// space used [last].
String spaceToOpen(String choice, String last) =>
    choice == openLastSpace || choice == askForSpace ? last : choice;

/// What a space is for.
enum SpaceKind {
  personal('Personal', 'Your own money and plan'),
  business('Business', 'Sales, stock, wages and profit'),
  household('Household', 'Shared home costs with family'),
  savingsGroup('Savings group', 'Contributions, payouts and loans'),
  rentalProperty('Rental property', 'Rent in, repairs and profit'),
  farm('Farm', 'Inputs, labour and harvest sales'),
  other('Something else', 'A project or anything to keep apart');

  const SpaceKind(this.label, this.hint);

  final String label;
  final String hint;

  /// Kinds that earn and spend to make a profit.
  bool get makesProfit =>
      this == business || this == rentalProperty || this == farm;

  /// Kinds whose transactions can be money lent or borrowed between the
  /// person, friends and family ("I lent this"). A business, rental, farm
  /// or savings group keeps what people owe it with its own records.
  bool get tracksLending =>
      this == personal || this == household || this == other;
}

/// One set of money kept apart: its own encrypted database with accounts,
/// categories, Plan, goals and insights.
class Space {
  const Space({
    required this.id,
    required this.name,
    required this.kind,
    this.tills = const [],
    this.paybills = const [],
    this.pochi = false,
  });

  static const personal = Space(
    id: personalSpaceId,
    name: 'Personal',
    kind: SpaceKind.personal,
  );

  final String id;
  final String name;
  final SpaceKind kind;

  /// Buy Goods till numbers whose payments belong here (issue #149).
  final List<String> tills;

  /// Paybill numbers whose payments belong here.
  final List<String> paybills;

  /// Whether payments to the line's Pochi la Biashara belong here.
  final bool pochi;

  /// Letters for the space's badge: `Vegetable stall` is `V`.
  String get initial =>
      name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();

  Space copyWith({
    String? name,
    SpaceKind? kind,
    List<String>? tills,
    List<String>? paybills,
    bool? pochi,
  }) => Space(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    tills: tills ?? this.tills,
    paybills: paybills ?? this.paybills,
    pochi: pochi ?? this.pochi,
  );

  static Space? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final kind = SpaceKind.values.asNameMap()[json['kind']];
    if (id is! String || name is! String || kind == null) return null;
    if (!RegExp(r'^[a-z0-9]{1,32}$').hasMatch(id)) return null;
    return Space(
      id: id,
      name: name,
      kind: kind,
      tills: _numbers(json['tills'], isTillNumber),
      paybills: _numbers(json['paybills'], isPaybillNumber),
      pochi: json['pochi'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    if (tills.isNotEmpty) 'tills': tills,
    if (paybills.isNotEmpty) 'paybills': paybills,
    if (pochi) 'pochi': true,
  };
}

List<String> _numbers(Object? raw, bool Function(String) valid) => [
  if (raw is List)
    for (final n in raw)
      if (n is String && valid(n)) n,
];

/// Every space, Personal first.
List<Space> spacesFromJson(Map<String, Object?>? json) {
  final raw = json?['spaces'];
  final spaces = <Space>[Space.personal];
  if (raw is List) {
    for (final item in raw) {
      final space = Space.fromJson(item);
      if (space != null && space.id != personalSpaceId) spaces.add(space);
    }
  }
  return spaces;
}

Map<String, Object?> spacesToJson(List<Space> spaces) => {
  'spaces': [
    for (final s in spaces)
      if (s.id != personalSpaceId) s.toJson(),
  ],
};

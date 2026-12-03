import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/spaces/money_markers.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';

void main() {
  // Synthetic numbers only.
  const stall = Space(
    id: 'stall1',
    name: 'Stall',
    kind: SpaceKind.business,
    tills: ['111222', '33344'],
  );
  const shop = Space(
    id: 'shop1',
    name: 'Shop',
    kind: SpaceKind.business,
    pochi: true,
  );
  const home = Space(
    id: 'home1',
    name: 'Home',
    kind: SpaceKind.household,
    tills: ['999888'],
    pochi: true,
  );
  final spaces = [Space.personal, home, stall, shop];

  test('a till payment goes to the space that named the till', () {
    expect(spaceForMarker(spaces, till: '111222'), 'stall1');
    expect(spaceForMarker(spaces, till: '33344', toPochi: true), 'stall1');
  });

  test('a Pochi payment goes to the business that claims the Pochi', () {
    expect(spaceForMarker(spaces, toPochi: true), 'shop1');
  });

  test('anything unclaimed stays where it is', () {
    expect(spaceForMarker(spaces), isNull);
    expect(spaceForMarker(spaces, till: '555666'), isNull);
    // Only a business claims money this way.
    expect(spaceForMarker(spaces, till: '999888'), isNull);
    expect(spaceForMarker([Space.personal, home], toPochi: true), isNull);
  });

  test('till numbers are 5 to 7 digits and show masked', () {
    expect(isTillNumber('12345'), isTrue);
    expect(isTillNumber('1234567'), isTrue);
    expect(isTillNumber('1234'), isFalse);
    expect(isTillNumber('12345678'), isFalse);
    expect(isTillNumber('12a45'), isFalse);
    expect(maskTill('512004'), '512 *** 4');
  });

  test('tills and Pochi survive the saved list', () {
    final back = spacesFromJson(spacesToJson(spaces));
    expect(back[2].tills, ['111222', '33344']);
    expect(back[3].pochi, isTrue);
    expect(
      Space.fromJson({
        'id': 'x1',
        'name': 'X',
        'kind': 'business',
        'tills': ['12', '123456', 7],
      })!.tills,
      ['123456'],
    );
  });
}

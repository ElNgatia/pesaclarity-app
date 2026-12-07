// One place for a business's tills and paybills: those named on a line
// before spaces kept their own move onto their spaces, and routing reads
// them there.
// Synthetic numbers only.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/spaces/line_routing.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';

void main() {
  const stall = Space(
    id: 'stall',
    name: 'Stall',
    kind: SpaceKind.business,
    tills: ['111222'],
    pochi: true,
  );
  final spaces = [Space.personal, stall];

  RoutingRules saved() {
    final base = const RoutingRules().withNewShare('mpesa', 'stall');
    return base.withChannels(
      'mpesa',
      base
          .channelsOn('mpesa')
          .withNumber(ChannelKind.till, '123456', 'stall')
          .withNumber(ChannelKind.till, '111222', 'stall')
          .withNumber(ChannelKind.till, '765432', 'gone')
          .withNumber(ChannelKind.paybill, '400200', 'stall')
          .withNumber(ChannelKind.paybill, '500300', 'gone')
          .withNotOurs(ChannelKind.till, '999000')
          .copyWith(customersToNumber: true),
    );
  }

  test(
    'moves line tills and paybills onto their spaces, keeping everything else',
    () {
      // As saved on a phone before the update, read back from JSON.
      final before = RoutingRules.fromJson(saved().toJson());
      final moved = moveMarkersToSpaces(before, spaces);
      expect(moved.changed, isTrue);
      final after = moved.spaces.firstWhere((s) => s.id == 'stall');
      expect(after.tills, ['111222', '123456']);
      expect(after.paybills, ['400200']);
      expect(after.pochi, isTrue);
      expect(after.name, 'Stall');
      final line = moved.rules.channelsOn('mpesa');
      expect(line.numbers, {'till:765432': 'gone', 'paybill:500300': 'gone'});
      expect(line.notOurs, {'till:999000'});
      expect(line.customersToNumber, isTrue);
      expect(moved.rules.sharedLines, before.sharedLines);
      // Saved and read again, both survive.
      final spacesBack = spacesFromJson(spacesToJson(moved.spaces));
      expect(spacesBack.firstWhere((s) => s.id == 'stall').tills, [
        '111222',
        '123456',
      ]);
      expect(spacesBack.firstWhere((s) => s.id == 'stall').paybills, [
        '400200',
      ]);
    },
  );

  test('running it again moves nothing', () {
    final once = moveMarkersToSpaces(saved(), spaces);
    final twice = moveMarkersToSpaces(once.rules, once.spaces);
    expect(twice.changed, isFalse);
    expect(twice.spaces, same(once.spaces));
  });

  test('routing reads a till or paybill from its space', () {
    final moved = moveMarkersToSpaces(saved(), spaces);
    const till = ReceivedThrough(ChannelKind.till, number: '123456');
    expect(
      moved.rules.routeOf('mpesa', till, spaces: moved.spaces).spaceId,
      'stall',
    );
    // A till named in Manage spaces routes too.
    const other = ReceivedThrough(ChannelKind.till, number: '111222');
    expect(
      const RoutingRules()
          .withNewShare('mpesa', 'stall')
          .routeOf('mpesa', other, spaces: spaces)
          .spaceId,
      'stall',
    );
    const paybill = ReceivedThrough(ChannelKind.paybill, number: '400200');
    expect(
      moved.rules.routeOf('mpesa', paybill, spaces: moved.spaces).spaceId,
      'stall',
    );
    expect(
      moved.rules.channelsOn('mpesa').spaceOf(ChannelKind.paybill, '400200'),
      isNull,
    );
    // A paybill whose space is gone still routes from the line.
    const kept = ReceivedThrough(ChannelKind.paybill, number: '500300');
    expect(
      moved.rules.routeOf('mpesa', kept, spaces: moved.spaces).spaceId,
      'gone',
    );
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/domain/sharing/share_merge.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';

import '../../helpers/share_phones.dart';

/// Achieng (Owner), Jane and Brian, each knowing the others, with Brian
/// then removed on Achieng's phone. Nobody else has heard: the others
/// still have the first space key only.
Future<(Phone, Phone, Phone)> _brianRemoved() async {
  final me = Phone('Achieng');
  final jane = Phone('Jane');
  final brian = Phone('Brian');
  await me.account('Cash box');
  await share(me, {jane: ShareRole.member, brian: ShareRole.member});
  await me.sendTo(jane);
  me.now += 1000;
  await me.repo.remove(await brian.id);
  return (me, jane, brian);
}

Future<int> _cash(Phone p) async =>
    (await p.db.select(p.db.accounts).getSingle()).id;

Future<int> _epoch(Phone p) async => (await p.repo.state())!.epoch;

/// The space key [p] holds for [epoch].
Future<List<int>> _key(Phone p, int epoch) async => base64Url.decode(
  (jsonDecode((await p.repo.state())!.keys) as Map)['$epoch'] as String,
);

/// A file sealed on [by]'s phone, with its own key pair, that says it is
/// from [from].
Future<List<int>> _sealed({
  required Phone by,
  required Phone from,
  required Phone to,
  required int epoch,
  required List<int> spaceKey,
  bool carryKey = false,
}) async {
  final s = (await by.repo.state())!;
  final toId = await to.id;
  return ShareCodec().seal(
    header: ShareFileHeader(
      space: s.spaceShareId,
      file: 'made-by-hand-$epoch-$carryKey',
      from: await from.id,
      to: toId,
      epoch: epoch,
      at: DateTime.utc(2026, 11, 22),
    ),
    spaceKey: spaceKey,
    mySeed: s.seed,
    theirPublic: (await by.repo.members())[toId]!.publicKey!,
    payload: const {'changes': []},
    carryKey: carryKey,
  );
}

/// Refused for good: group sync passes such a file over, and does not keep
/// it to try again.
final _neverOpens = isA<ShareRefused>().having(
  (e) => e.mayOpenLater,
  'mayOpenLater',
  isFalse,
);

void main() {
  group('a file sealed before its sender heard of a removal', () {
    test('reaches the Owner: its sender is still in the space', () async {
      final (me, jane, brian) = await _brianRemoved();
      expect(await _epoch(me), 1);
      expect(await _epoch(jane), 0);

      jane.now += 2000;
      await jane.spend(await _cash(jane), 'Naivas', 2340);
      final out = await jane.repo.buildUpdate(await me.id, spaceName: 'Home');
      await jane.repo.markSent(out);
      expect(ShareCodec().readHeader(out.bytes).epoch, 0);

      expect((await me.repo.preview(out.bytes)).outcome.added, hasLength(1));
      final outcome = await me.repo.apply(out.bytes);
      expect(outcome.refused, isEmpty);
      expect(await me.payees(), ['Naivas']);
      // It does not bring the old key back.
      expect(await _epoch(me), 1);

      // The Owner's next file still tells Jane's phone, which has nothing
      // to send again.
      me.now += 1000;
      await me.sendTo(jane);
      expect(await _epoch(jane), 1);
      expect((await jane.repo.members())[await brian.id]!.removed, isTrue);
      expect(await jane.payees(), ['Naivas']);
      final again = await jane.repo.buildUpdate(await me.id, spaceName: 'Home');
      expect(again.added + again.changed, 0);
    });

    test("the removed member's own file is still refused", () async {
      final (me, jane, brian) = await _brianRemoved();
      // His phone has not heard either, and seals under the old key.
      brian.now += 2000;
      await brian.spend(await _cash(brian), 'Sneaky', 1);
      final toOwner = await brian.repo.buildUpdate(
        await me.id,
        spaceName: 'Home',
      );
      final toJane = await brian.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home',
      );
      expect(ShareCodec().readHeader(toOwner.bytes).epoch, 0);

      await expectLater(
        me.repo.apply(toOwner.bytes),
        throwsA(
          isA<ShareRefused>().having(
            (e) => e.message,
            'message',
            const ShareRefused.notMember().message,
          ),
        ),
      );
      expect(await me.payees(), isEmpty);

      // Jane's phone refuses it too, once the Owner's file has told it.
      me.now += 1000;
      await me.sendTo(jane);
      await expectLater(jane.repo.apply(toJane.bytes), throwsA(_neverOpens));
      expect(await jane.payees(), isEmpty);
    });

    test('the removed member cannot make one in the name of someone who '
        'stays, though he knows the old key', () async {
      final (me, jane, brian) = await _brianRemoved();
      // Sealed with the old space key and Brian's own key pair, as Jane's:
      // only Jane's or the Owner's key pair makes the secret it needs.
      for (final carryKey in [false, true]) {
        final forged = await _sealed(
          by: brian,
          from: jane,
          to: me,
          epoch: 0,
          spaceKey: await _key(brian, 0),
          carryKey: carryKey,
        );
        await expectLater(me.repo.apply(forged), throwsA(_neverOpens));
      }
    });

    test("the removed member's changes are refused inside another "
        "member's file", () async {
      final (me, jane, brian) = await _brianRemoved();
      // Jane's phone has not heard, so it still takes Brian's file, and
      // passes his change on with her own.
      brian.now += 2000;
      await brian.spend(await _cash(brian), 'Sneaky', 1);
      await brian.sendTo(jane);
      expect(await jane.payees(), ['Sneaky']);
      jane.now += 3000;
      await jane.spend(await _cash(jane), 'Naivas', 2340);
      final out = await jane.repo.buildUpdate(await me.id, spaceName: 'Home');

      final outcome = await me.repo.apply(out.bytes);
      expect(outcome.refused.map((c) => c.hlc.node).toSet(), {await brian.id});
      expect(await me.payees(), ['Naivas']);
    });

    test('opens under the key this phone holds for it, after two '
        'removals too', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane');
      final brian = Phone('Brian');
      final otieno = Phone('Otieno');
      await me.account('Cash box');
      await share(me, {
        jane: ShareRole.member,
        brian: ShareRole.member,
        otieno: ShareRole.member,
      });
      await me.sendTo(jane);
      me.now += 1000;
      await me.repo.remove(await otieno.id);
      await me.sendTo(jane);
      me.now += 1000;
      await me.repo.remove(await brian.id);
      expect(await _epoch(me), 2);
      expect(await _epoch(jane), 1);

      // From the second key on, a file carries its key, and opens with
      // the one it carries. One that carries any other key is refused.
      final other = await _sealed(
        by: jane,
        from: jane,
        to: me,
        epoch: 1,
        spaceKey: ShareCodec().newSpaceKey(),
        carryKey: true,
      );
      await expectLater(me.repo.apply(other), throwsA(_neverOpens));

      jane.now += 5000;
      await jane.spend(await _cash(jane), 'Naivas', 2340);
      final out = await jane.repo.buildUpdate(await me.id, spaceName: 'Home');
      final header = ShareCodec().readHeader(out.bytes);
      expect(header.epoch, 1);
      expect(header.rekeyWrapped, isNotNull);
      await me.repo.apply(out.bytes);
      expect(await me.payees(), ['Naivas']);
      expect(await _epoch(me), 2);
    });

    test('is refused by a phone that never had that key', () async {
      final (me, _, _) = await _brianRemoved();
      // Otieno joins after the removal: his phone starts at the new key.
      final otieno = Phone('Otieno');
      await share(me, {otieno: ShareRole.member});
      expect(jsonDecode((await otieno.repo.state())!.keys), hasLength(1));
      for (final carryKey in [false, true]) {
        final file = await _sealed(
          by: me,
          from: me,
          to: otieno,
          epoch: 0,
          spaceKey: await _key(me, 0),
          carryKey: carryKey,
        );
        await expectLater(otieno.repo.apply(file), throwsA(_neverOpens));
      }
    });

    test("the Owner's own older file opens after a newer one", () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane');
      final brian = Phone('Brian');
      final cash = await me.account('Cash box');
      await share(me, {jane: ShareRole.member, brian: ShareRole.member});
      await me.sendTo(jane);
      me.now += 1000;
      await me.spend(cash, 'Rent', 25000);
      final before = await me.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home',
      );
      await me.repo.markSent(before);
      me.now += 1000;
      await me.repo.remove(await brian.id);
      await me.spend(cash, 'School fees', 9000);
      final after = await me.repo.buildUpdate(await jane.id, spaceName: 'Home');
      await me.repo.markSent(after);

      // The two files reach Jane's phone the wrong way round.
      await jane.repo.apply(after.bytes);
      expect(await _epoch(jane), 1);
      await jane.repo.apply(before.bytes);
      expect(await jane.payees(), ['Rent', 'School fees']);
      expect(await _epoch(jane), 1);
    });
  });
}

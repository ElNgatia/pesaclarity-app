import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart'
    hide ParserPack;
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/repositories/balances_repair.dart';
import 'package:pesaclarity/src/data/repositories/institutions_repository.dart';
import 'package:pesaclarity/src/data/repositories/message_reads_repository.dart';
import 'package:pesaclarity/src/data/repositories/review_inbox_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/features/accounts/domain/institution.dart';
import 'package:pesaclarity/src/features/sms/application/message_recheck.dart';
import 'package:pesaclarity/src/features/sms/application/paste_messages.dart';
import 'package:pesaclarity/src/features/sms/application/read_again.dart';
import 'package:pesaclarity/src/features/sms/application/sms_capture_providers.dart';
import 'package:pesaclarity/src/features/sms/application/sms_ingestor.dart';
import 'package:pesaclarity/src/features/sms/data/sms_source.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../helpers/fake_sms_source.dart';
import '../../helpers/test_app.dart';

// Standard Chartered's messages print no time, code or balance, so every
// payment like another reads the same (synthetic messages).
const _salary =
    'Dear Client, KES 25000.00 has been deposited to Acc. ending with 0000. '
    'For any queries call 0700 000 000';
const _lunch =
    'Dear Client, a transaction of KES 850.00 was made on card ending 0003 '
    'at SAMPLE CAFE TWO 0000000 on 2026-11-08. For any queries call '
    '0700 000 000';

SmsMessage _sc(String body, DateTime at) =>
    SmsMessage(sender: 'StanChart', body: body, receivedAt: at);

final _october = _sc(_salary, DateTime.utc(2026, 10, 28, 6));
final _november = _sc(_salary, DateTime.utc(2026, 11, 27, 6));
final _lunchOne = _sc(_lunch, DateTime.utc(2026, 11, 8, 9, 30));
final _lunchTwo = _sc(_lunch, DateTime.utc(2026, 11, 8, 15, 10));

void main() {
  late AppDatabase db;
  late SmsIngestor ingestor;
  final bank = institutionCatalogue.singleWhere(
    (i) => i.id == 'standard_chartered',
  );

  setUp(() {
    db = openTestDatabase();
    ingestor = SmsIngestor(
      accounts: DriftAccountsRepository(db),
      transactions: DriftTransactionsRepository(db),
      reviewInbox: DriftReviewInboxRepository(db),
      reads: MessageReadsRepository(db),
      parse: (packs, messages) async => parseAll(packs, messages),
    );
  });

  Future<List<TransactionRecord>> rows() => (db.select(
    db.transactions,
  )..orderBy([(t) => OrderingTerm.asc(t.occurredAt)])).get();

  Future<int> ingest(List<SmsMessage> messages, {bool again = false}) async =>
      (await ingestor.ingest(messages, [bank], again: again)).added;

  test('two payments whose messages read the same are both kept, told apart '
      'by when each arrived', () async {
    var added = 0;
    for (final m in [_october, _november, _lunchOne, _lunchTwo]) {
      added += await ingest([m]);
    }
    expect(added, 4);
    expect(
      [for (final r in await rows()) r.amountMinor],
      [2500000, 85000, 85000, 2500000],
    );
    // In one batch, as the first scan reads them.
    final other = openTestDatabase();
    final first = await SmsIngestor(
      accounts: DriftAccountsRepository(other),
      transactions: DriftTransactionsRepository(other),
      reviewInbox: DriftReviewInboxRepository(other),
      reads: MessageReadsRepository(other),
      parse: (packs, messages) async => parseAll(packs, messages),
    ).ingest([_october, _lunchOne, _lunchTwo, _november], [bank]);
    expect(first.added, 4);
  });

  test('the same message read twice is still one payment, however it is '
      'read', () async {
    expect(await ingest([_october, _lunchOne]), 2);

    // The live stream, then the scan of the inbox (or the iPhone's queue)
    // when the app comes back: the same time.
    expect(await ingest([_october]), 0);
    // A phone that keeps no network time: the inbox says when the phone
    // got it, seconds after the live stream did.
    expect(
      await ingest([
        _sc(_salary, _october.receivedAt.add(const Duration(seconds: 40))),
      ]),
      0,
    );
    // Read messages again, with the same readers.
    expect(await ingest([_october, _lunchOne], again: true), 0);
    // A recheck after a reader update keeps each where it was.
    await ingest([_november]);
    final before = await rows();
    await MessageRecheck(
      db: db,
      source: FakeSmsSource(inbox: [_october, _lunchOne, _november]),
      accounts: DriftAccountsRepository(db),
      settings: DriftAppSettingsRepository(db),
      parse: (packs, messages) async => parseAll(packs, messages),
    ).recheck([bank]);
    final after = await rows();
    expect(
      [for (final r in after) (r.id, r.accountId, r.occurredAt)],
      [for (final r in before) (r.id, r.accountId, r.occurredAt)],
    );
    // A paste has no time it arrived: the same text is already in.
    final reading = await PasteReader(
      parse: (packs, messages) async => parseAll(packs, messages),
      ingestor: ingestor,
      now: () => DateTime.utc(2026, 11, 28, 9),
      reads: MessageReadsRepository(db),
      storedKeys: (keys) => storedDedupeKeys(db, keys),
    ).read(_salary, [bank]);
    expect(reading.payments.single.alreadyIn, isTrue);
    expect(await rows(), hasLength(3));
  });

  group('a message the network stamped minutes before the phone got it', () {
    // The network's stamp, and when the phone got the message: seven
    // minutes later, as when it was delayed on its way.
    final stamped = DateTime.utc(2026, 11, 27, 6);
    final got = stamped.add(const Duration(minutes: 7));
    SmsMessage fromPhone(DateTime receivedAt, {DateTime? arrivedAt}) =>
        PlatformSmsSource.fromChannel({
          'sender': 'StanChart',
          'body': _salary,
          'receivedAtMillis': receivedAt.millisecondsSinceEpoch,
          'arrivedAtMillis': ?arrivedAt?.millisecondsSinceEpoch,
        });

    test('read live, then from an inbox that keeps no network time, is one '
        'payment', () async {
      // The live stream gives both; this phone's inbox keeps only when it
      // got the message.
      expect(await ingest([fromPhone(stamped, arrivedAt: got)]), 1);
      expect(await ingest([fromPhone(got, arrivedAt: got)]), 0);
      expect(await ingest([fromPhone(got, arrivedAt: got)], again: true), 0);
      expect([for (final r in await rows()) r.occurredAt.toUtc()], [got]);
    });

    test('stored at the network time by an earlier version, it is the same '
        'message read again, and keeps that time', () async {
      // An earlier version stored the live stream's message at the
      // network's stamp.
      expect(await ingest([_sc(_salary, stamped)]), 1);

      final again = await ingestor.ingest(
        [fromPhone(stamped, arrivedAt: got)],
        [bank],
        again: true,
      );
      expect((again.added, again.updated), (0, 0));
      expect([for (final r in await rows()) r.occurredAt.toUtc()], [stamped]);
      // The recheck after a reader update finds it too.
      final before = await rows();
      await MessageRecheck(
        db: db,
        source: FakeSmsSource(inbox: [fromPhone(stamped, arrivedAt: got)]),
        accounts: DriftAccountsRepository(db),
        settings: DriftAppSettingsRepository(db),
        parse: (packs, messages) async => parseAll(packs, messages),
      ).recheck([bank]);
      expect(
        [for (final r in await rows()) (r.id, r.accountId, r.occurredAt)],
        [for (final r in before) (r.id, r.accountId, r.occurredAt)],
      );
    });
  });

  test('the repair on update keeps payments whose messages read the same, '
      'and still removes a message stored twice', () async {
    await ingest([_october, _november]);
    final october = (await rows()).first;
    // A copy of October's message, as an earlier version could store it.
    await db
        .into(db.transactions)
        .insert(
          october
              .toCompanion(true)
              .copyWith(
                id: const Value.absent(),
                dedupeKey: const Value('a key from an older reader'),
              ),
        );
    expect(await rows(), hasLength(3));

    final repaired = await repairBalances(db);

    expect(repaired.copies, 1);
    expect(
      [for (final r in await rows()) r.occurredAt.toUtc()],
      [_october.receivedAt, _november.receivedAt],
    );
  });

  group('after the update, once', () {
    final now = DateTime.utc(2026, 11, 28, 9);
    late FakeSmsSource source;

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          smsSourceProvider.overrideWithValue(source),
          clockProvider.overrideWithValue(() => now),
          smsParseBatchProvider.overrideWithValue(
            (packs, messages) async => parseAll(packs, messages),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    setUp(() async {
      source = FakeSmsSource(
        inbox: [_october, _lunchOne, _lunchTwo, _november],
      );
      addTearDown(source.close);
      await DriftInstitutionsRepository(db)
          .setSelected(bank.id, selected: true);
    });

    test('messages are read again, and the payments the earlier version '
        'dropped come back', () async {
      // As the earlier version left it: the first of each pair, read in
      // full by these readers.
      await ingest([_october, _lunchOne]);
      final c = container();
      await DriftAppSettingsRepository(db).writeJson(
        ReadAgainController.settingsKey,
        LastRead(readers: ReaderVersions.of([bank]), at: now).toJson(),
      );

      await c.read(readAgainControllerProvider.notifier).readIfNewer([bank]);
      expect(await rows(), hasLength(4));

      // Only once: a payment removed since stays removed.
      await db.delete(db.transactions).go();
      await c.read(readAgainControllerProvider.notifier).readIfNewer([bank]);
      expect(await rows(), isEmpty);
    });

    test('a first scan by this version is not read again for it', () async {
      final c = container();
      await c
          .read(readAgainControllerProvider.notifier)
          .noteFullRead([bank], at: now, messages: 4);
      final reads = source.reads.length;
      await c.read(readAgainControllerProvider.notifier).readIfNewer([bank]);
      expect(source.reads, hasLength(reads));
    });

    test('accounts whose messages print a time or a code are not read '
        'again for it', () async {
      final mpesa = institutionCatalogue.singleWhere((i) => i.id == 'mpesa');
      final c = container();
      // Read in full by these readers, before this version: the repeats
      // were not read again.
      await DriftAppSettingsRepository(db).writeJson(
        ReadAgainController.settingsKey,
        LastRead(readers: ReaderVersions.of([mpesa]), at: now).toJson(),
      );
      final reads = source.reads.length;
      await c.read(readAgainControllerProvider.notifier).readIfNewer([mpesa]);
      expect(source.reads, hasLength(reads));
    });
  });
}

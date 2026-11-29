import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/statements/statement_dedupe.dart';

DedupeFields _fields({
  int amount = 150000,
  TransactionDirection direction = TransactionDirection.outflow,
  DateTime? at,
  String? receipt,
  String? counterparty,
  String? key,
  bool dayOnly = false,
  TransactionKind? kind,
}) => DedupeFields(
  dayOnly: dayOnly,
  kind: kind,
  amountMinor: amount,
  direction: direction,
  occurredAt: at ?? DateTime.utc(2026, 10, 26, 6, 15),
  receipt: receipt,
  counterparty: counterparty,
  dedupeKey: key,
);

void main() {
  test('matches the same dedupe key', () {
    expect(
      matchStatementLines(
        [_fields(key: 'TJA0000001|150000|2026-10-26T06:15Z')],
        [
          LedgerCandidate(
            7,
            _fields(key: 'TJA0000001|150000|2026-10-26T06:15Z'),
          ),
        ],
      ),
      [7],
    );
  });

  test('the same dedupe key the other way, or of another kind, is other '
      'money', () {
    // A payment Fuliza paid in full and Fuliza's line for it print one
    // code, amount and minute.
    const key = 'TJC0000003|100000|2026-10-26T10:45Z';
    final payment = LedgerCandidate(
      1,
      _fields(
        amount: 100000,
        receipt: 'TJC0000003',
        key: key,
        kind: TransactionKind.till,
      ),
    );
    final draw = LedgerCandidate(
      2,
      _fields(
        amount: 100000,
        direction: TransactionDirection.inflow,
        receipt: 'TJC0000003',
        key: '$key|inflow|fulizaDraw',
        kind: TransactionKind.fulizaDraw,
      ),
    );
    expect(
      matchStatementLines(
        [
          _fields(
            amount: 100000,
            direction: TransactionDirection.inflow,
            receipt: 'TJC0000003',
            key: key,
            kind: TransactionKind.fulizaDraw,
          ),
          _fields(
            amount: 100000,
            receipt: 'TJC0000003',
            key: key,
            kind: TransactionKind.till,
          ),
        ],
        [payment, draw],
      ),
      [2, 1],
    );
    expect(
      matchStatementLines(
        [_fields(key: 'K', kind: TransactionKind.fulizaRepayment)],
        [LedgerCandidate(5, _fields(key: 'K', kind: TransactionKind.till))],
      ),
      [null],
    );
    expect(
      matchStatementLines(
        [_fields(key: 'K', kind: TransactionKind.sent)],
        [LedgerCandidate(5, _fields(key: 'K', kind: TransactionKind.bank))],
      ),
      [5],
      reason: 'a bank alert can be any kind',
    );
  });

  test('matches the same receipt and amount at a different time', () {
    expect(
      matchStatementLines(
        [_fields(receipt: 'TJA0000001')],
        [
          LedgerCandidate(
            3,
            _fields(
              receipt: 'tja0000001',
              at: DateTime.utc(2026, 10, 26, 7, 40),
            ),
          ),
        ],
      ),
      [3],
    );
  });

  test('keeps a Fuliza draw that shares its payment receipt', () {
    expect(
      matchStatementLines(
        [
          _fields(receipt: 'TJA0000002', amount: 50000),
          _fields(
            receipt: 'TJA0000002',
            amount: 30000,
            direction: TransactionDirection.inflow,
          ),
        ],
        [LedgerCandidate(1, _fields(receipt: 'TJA0000002', amount: 50000))],
      ),
      [1, null],
    );
  });

  test('matches amount and counterparty within the window', () {
    final sms = LedgerCandidate(
      5,
      _fields(counterparty: 'Jane Doe', at: DateTime.utc(2026, 10, 26, 6, 20)),
    );
    expect(
      matchStatementLines(
        [_fields(receipt: 'TJA0000001', counterparty: 'JANE DOE')],
        [sms],
      ),
      [5],
    );
    expect(
      matchStatementLines(
        [_fields(counterparty: 'JANE DOE', at: DateTime.utc(2026, 10, 26, 7))],
        [sms],
      ),
      [null],
      reason: 'outside the window',
    );
  });

  test('different receipts are different transactions', () {
    expect(
      matchStatementLines(
        [_fields(receipt: 'TJA0000001', counterparty: 'JANE DOE')],
        [
          LedgerCandidate(
            2,
            _fields(receipt: 'TJA0000009', counterparty: 'JANE DOE'),
          ),
        ],
      ),
      [null],
    );
  });

  test('two identical lines need two ledger rows to both match', () {
    final line = _fields(counterparty: 'EXAMPLE GROCERS', amount: 35000);
    expect(matchStatementLines([line, line], [LedgerCandidate(9, line)]), [
      9,
      null,
    ]);
  });

  group('a statement row with only a date', () {
    // Midnight East Africa Time on 2 September 2026.
    final day = DateTime.utc(2026, 9, 1, 21);
    const eat = Duration(hours: 3);

    List<int?> match(DedupeFields line, DedupeFields sms) =>
        matchStatementLines([line], [LedgerCandidate(3, sms)], dayOffset: eat);

    test('matches an SMS with no reference on its day', () {
      expect(
        match(
          _fields(at: day, receipt: 'FT26245AAA03', dayOnly: true),
          _fields(
            at: DateTime.utc(2026, 9, 2, 7, 12),
            counterparty: 'Pesalink Outgoing',
          ),
        ),
        [3],
      );
    });

    test('matches an SMS whose reference is of another kind', () {
      expect(
        match(
          _fields(at: day, receipt: 'FT26245AAA03', dayOnly: true),
          _fields(
            at: DateTime.utc(2026, 9, 2, 20, 50),
            receipt: 'ABCD000000000001',
          ),
        ),
        [3],
      );
    });

    test('keeps apart another day, another amount or another FT reference', () {
      final line = _fields(at: day, receipt: 'FT26245AAA03', dayOnly: true);
      expect(match(line, _fields(at: DateTime.utc(2026, 9, 2, 21, 5))), [
        null,
      ], reason: 'the next day in Nairobi');
      expect(
        match(line, _fields(at: DateTime.utc(2026, 9, 2, 7), amount: 100)),
        [null],
      );
      expect(
        match(
          line,
          _fields(at: DateTime.utc(2026, 9, 2, 7), receipt: 'FT26245AAA99'),
        ),
        [null],
      );
    });

    test('a row with a time keeps to the time window', () {
      expect(
        match(
          _fields(at: day, receipt: 'TJA0000001'),
          _fields(at: DateTime.utc(2026, 9, 2, 7)),
        ),
        [null],
      );
    });

    group('a card payment its message gave in dollars', () {
      // USD 10.00, about KES 1,300 at the day's rate.
      DedupeFields card({int inShillings = 130000}) => DedupeFields(
        amountMinor: 1000,
        direction: TransactionDirection.outflow,
        occurredAt: DateTime.utc(2026, 9, 2, 18, 6),
        inLineCurrencyMinor: inShillings,
      );

      test("matches the line for it in the account's currency", () {
        expect(
          matchStatementLines(
            [
              _fields(
                at: day,
                amount: 129000,
                receipt: 'FT26245AAA02',
                dayOnly: true,
              ),
            ],
            [LedgerCandidate(3, card())],
            dayOffset: eat,
          ),
          [3],
        );
      });

      test('matches none when two lines could be it', () {
        // The bank's debit for it and a purchase in shillings that day: the
        // purchase is closer to the day's rate, and either could be it.
        expect(
          matchStatementLines(
            [
              _fields(
                at: day,
                amount: 125000,
                receipt: 'FT26245AAA01',
                dayOnly: true,
              ),
              _fields(
                at: day,
                amount: 136000,
                receipt: 'FT26245AAA02',
                dayOnly: true,
              ),
            ],
            [LedgerCandidate(3, card())],
            dayOffset: eat,
          ),
          [null, null],
        );
        // Two lines of one amount: either is the same money.
        expect(
          matchStatementLines(
            [
              _fields(at: day, amount: 129000, dayOnly: true),
              _fields(at: day, amount: 129000, dayOnly: true),
            ],
            [LedgerCandidate(3, card())],
            dayOffset: eat,
          ),
          [3, null],
        );
        // One line two payments of different amounts could be.
        expect(
          matchStatementLines(
            [_fields(at: day, amount: 129000, dayOnly: true)],
            [
              LedgerCandidate(3, card()),
              LedgerCandidate(4, card(inShillings: 124000)),
            ],
            dayOffset: eat,
          ),
          [null],
        );
      });

      test('never by its amount, another day or beyond the card rule', () {
        // KES 10.00 on its day is not USD 10.00.
        expect(match(_fields(at: day, amount: 1000, dayOnly: true), card()), [
          null,
        ]);
        expect(
          match(
            _fields(at: DateTime.utc(2026, 9, 2, 21), dayOnly: true),
            card(inShillings: 150000),
          ),
          [null],
          reason: 'the next day in Nairobi',
        );
        // KES 1,500 for about 1,300: more than the 10% a card allows.
        expect(match(_fields(at: day, dayOnly: true), card()), [null]);
      });
    });
  });
}

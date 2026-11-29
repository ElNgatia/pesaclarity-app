import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/reader/notice_format.dart';

void main() {
  test('messages that show money in any form are not notices', () {
    for (final message in [
      'You have received 5,000/= from JOHN KAMAU on 12/11/26. Ref 12',
      'Your account has been credited with 50000 on 25/11.',
      'Amount KES:500 received from JOHN KAMAU',
      'You have received 500 KES from JOHN KAMAU',
      'KES  500 received from JOHN KAMAU',
      'Kshs:1,500 deposited to your account',
      'Ksh500 received from JOHN KAMAU',
      'You have received 1,250 from JOHN KAMAU',
      'You have received 12.50 from JOHN KAMAU',
      'Pay USD 20 for your plan',
      r'Pay $20 for your plan',
      'Your balance is 20 UGX',
    ]) {
      expect(noticeFormat(message), isNull, reason: message);
    }
  });

  test('notices differing only in short numbers share a format', () {
    String offer(int ref) =>
        'Dear Customer, enjoy double data this weekend. Dial *000# to buy. '
        'Ref $ref';
    expect(noticeFormat(offer(100)), isNotNull);
    expect(noticeFormat(offer(100)), noticeFormat(offer(101)));
    expect(
      noticeFormat(
        'Dear Customer,  enjoy double data this weekend. Dial '
        '*000# to buy. Ref 7',
      ),
      noticeFormat(offer(100)),
    );
    expect(
      noticeFormat(
        'Dear Customer, enjoy triple data this weekend. Dial '
        '*000# to buy. Ref 100',
      ),
      isNot(noticeFormat(offer(100))),
    );
  });

  test('a word that only holds the letters of a currency is not money', () {
    for (final message in [
      'Shop for less this weekend at your nearest agent.',
      'Push notifications are on. Dial *234# for usage.',
      'Europe roaming bundles are now available.',
    ]) {
      expect(noticeFormat(message), isNotNull, reason: message);
    }
  });
}

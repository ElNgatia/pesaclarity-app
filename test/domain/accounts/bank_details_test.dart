import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/accounts/bank_details.dart';

void main() {
  test('bank details keep what was typed, a line each when printed', () {
    final bank = BankDetails.fromJson({
      'bankName': ' Equity Bank ',
      'branch': 'Westlands',
      'swift': 'eqblkena',
      'accountName': 'Amina Consulting',
    });
    expect(bank.lines, [
      'Bank: Equity Bank · Branch: Westlands',
      'SWIFT/BIC: EQBLKENA',
      'Account name: Amina Consulting',
    ]);
    expect(BankDetails.fromJson(bank.toJson()).lines, bank.lines);
  });

  test('blank details are empty and print nothing', () {
    final bank = BankDetails.fromJson({'bankName': '  ', 'swift': ''});
    expect(bank.isEmpty, isTrue);
    expect(bank.toJson(), isEmpty);
    expect(BankDetails.fromJson('not a map').isEmpty, isTrue);
  });
}

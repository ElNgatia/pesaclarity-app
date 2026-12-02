import '../enums.dart';
import '../time/calendar.dart';

/// One way a new sale is paid, and how much.
class SalePart {
  const SalePart(this.method, this.amountMinor)
    : assert(amountMinor > 0, 'parts are positive');

  final SalePaymentMethod method;
  final int amountMinor;
}

/// Who pays later for a credit part, and when they said they would.
class CreditTerms {
  const CreditTerms({required this.customer, this.dueDate});

  final String customer;
  final CalendarDate? dueDate;
}

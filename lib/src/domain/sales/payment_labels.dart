import '../enums.dart';

/// How [method] is labelled on its own: `Cash`, `On credit`.
String methodLabel(SalePaymentMethod method) => switch (method) {
  SalePaymentMethod.cash => 'Cash',
  SalePaymentMethod.mpesa => 'M-Pesa',
  SalePaymentMethod.bank => 'Bank',
  SalePaymentMethod.credit => 'On credit',
};

/// The name of [method] in a sentence: `M-Pesa`, `bank`.
String methodName(SalePaymentMethod method) => switch (method) {
  SalePaymentMethod.cash => 'cash',
  SalePaymentMethod.mpesa => 'M-Pesa',
  SalePaymentMethod.bank => 'bank',
  SalePaymentMethod.credit => 'credit',
};

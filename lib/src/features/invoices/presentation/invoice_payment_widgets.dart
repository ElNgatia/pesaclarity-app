import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/documents/invoice_payment.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/format/date_labels.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/invoice_payments.dart';
import '../application/invoice_providers.dart';
import 'invoice_payment_screen.dart';

String _left(InvoiceView v) =>
    formatMoney(Money(v.leftMinor, currency: v.invoice.currency));

/// On money in to a business: the open invoice it likely pays, to mark
/// paid, or another to choose.
class InvoiceSuggestionCard extends ConsumerWidget {
  const InvoiceSuggestionCard({required this.transactionId, super.key});

  final int transactionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found =
        ref.watch(invoiceSuggestionsProvider(transactionId)).value ?? const [];
    if (found.isEmpty) return const SizedBox.shrink();
    final best = found.first;
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final names = best.map((v) => v.invoice.number).join(' and ');
    void open(Iterable<int> ids) => context.push(
      AppRoutes.invoicePayment(ids, transactionId: transactionId),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        key: const Key('invoice-suggestion'),
        child: Padding(
          padding: const EdgeInsets.all(Layout.cardPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Pays an invoice?', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                [
                  for (final v in best)
                    '${v.invoice.number} · ${v.invoice.client} · ${_left(v)}',
                ].join('\n'),
                style: theme.textTheme.bodyMedium!.copyWith(
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('invoice-suggestion-paid'),
                onPressed: () => open(best.map((v) => v.invoice.id)),
                child: Text(
                  best.length == 1 ? 'Mark $names paid' : 'Mark both paid',
                ),
              ),
              TextButton(
                key: const Key('invoice-suggestion-other'),
                onPressed: () async {
                  final picked = await pickInvoices(
                    context,
                    best.map((v) => v.invoice.id),
                  );
                  if (picked != null && picked.isNotEmpty && context.mounted) {
                    open(picked);
                  }
                },
                child: const Text("It's for a different invoice"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// On an invoice: its payments, recording one, and its withholding
/// certificate.
class InvoicePaymentRows extends ConsumerWidget {
  const InvoicePaymentRows(this.invoiceId, {super.key});

  final int invoiceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = (ref.watch(invoicesProvider).value ?? const <InvoiceView>[])
        .where((v) => v.invoice.id == invoiceId)
        .firstOrNull;
    if (view == null) return const SizedBox.shrink();
    final cur = view.invoice.currency;
    final certificate = view.certificate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in view.payments)
          ListTile(
            key: Key('invoice-payment-${p.id}'),
            contentPadding: EdgeInsets.zero,
            title: Text('Paid ${shortDate(p.paidOn)}'),
            subtitle: p.breakdown.bankCostsMinor > 0
                ? Text(
                    '${formatMoney(Money(roundToWhole(p.breakdown.bankCostsMinor, p.breakdown.receivedCurrency), currency: p.breakdown.receivedCurrency))} '
                    'to bank costs',
                  )
                : null,
            trailing: Text(formatMoney(Money(p.appliedMinor, currency: cur))),
          ),
        if (view.leftMinor > 0)
          OutlinedButton.icon(
            key: const Key('invoice-record-payment'),
            icon: const Icon(Icons.payments_outlined),
            label: Text(
              view.paidMinor > 0
                  ? 'Record another payment'
                  : 'Record a payment',
            ),
            onPressed: () =>
                context.push(AppRoutes.invoicePayment([view.invoice.id])),
          ),
        if (certificate != null)
          SwitchListTile(
            key: const Key('invoice-certificate'),
            contentPadding: EdgeInsets.zero,
            value: certificate == CertificateStatus.received,
            onChanged: (received) => ref
                .read(invoicePaymentsControllerProvider)
                .setCertificate(view, received: received),
            title: const Text('Withholding certificate'),
            subtitle: Text(certificate.label),
          ),
      ],
    );
  }
}

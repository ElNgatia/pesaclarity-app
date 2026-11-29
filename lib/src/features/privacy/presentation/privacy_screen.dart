import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/privacy/consent.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/semantic_ids.dart';
import '../../../shared/widgets/sections.dart';
import '../../../theme/pesa_colors.dart';
import '../../app_status/application/update_check_choice.dart';
import '../application/consent_controller.dart';
import '../application/policy_providers.dart';
import 'privacy_choices_card.dart';
import 'privacy_widgets.dart';

/// Privacy, under Profile: promises, consent switches and the full policy.
class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(consentControllerProvider).value;
    final policy = ref.watch(privacyPolicyProvider).value;
    // The ADR 0024 choices come with policy 2.4, once it is agreed.
    final reporting = ref.watch(agreedToReportingPolicyProvider).value ?? false;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Semantics(
          identifier: SemanticIds.titlePrivacy,
          child: const Text('Privacy'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          const SectionLabel('In plain words'),
          PrivacyPromisesCard(counts: reporting),
          const SectionLabel('Your choices'),
          if (reporting)
            const PrivacyChoicesCard()
          else
            ConsentSwitchesCard(
              kinds: ConsentKind.values,
              values: record == null
                  ? null
                  : {for (final k in ConsentKind.values) k: record.valueOf(k)},
              onChanged: (kind, value) => ref
                  .read(consentControllerProvider.notifier)
                  .setChoice(kind, value),
            ),
          const SizedBox(height: 20),
          OutlinedButton(
            onPressed: () => context.go(AppRoutes.privacyPolicy),
            child: const Text('Read the full privacy policy'),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => context.go(AppRoutes.terms),
            child: const Text('Read the terms'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: policy == null
                ? null
                : () => emailPolicyCopy(context, ref),
            icon: const Icon(Icons.mail_outline),
            label: const Text('Email me a copy'),
          ),
          if (policy != null) ...[
            const SizedBox(height: 12),
            Text(
              policy.versionLine,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium!.copyWith(
                color: PesaColors.of(context).textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

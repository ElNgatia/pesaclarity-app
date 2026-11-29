import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/privacy/privacy_policy.dart';
import '../data/policy_source.dart';

/// The privacy policy that ships with this build of the app.
final privacyPolicyProvider = FutureProvider<PrivacyPolicy>(
  (ref) => loadBundledPolicy(rootBundle),
);

/// The terms that ship with this build of the app.
final termsProvider = FutureProvider<PrivacyPolicy>(
  (ref) => loadBundledDocument(rootBundle, 'terms'),
);

/// Hands the policy to the phone's email app as a draft with [subject] and
/// [body]; false when no email app took it.
Future<bool> composePolicyEmail(
  WidgetRef ref, {
  required String subject,
  required String body,
}) => ref.read(policyMailerProvider).compose(subject: subject, body: body);

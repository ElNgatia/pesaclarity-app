import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../routing/app_routes.dart';
import '../application/wrapped_providers.dart';

/// Every year with transactions, newest first, each opening its story.
class YourYearsScreen extends ConsumerWidget {
  const YourYearsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final years = ref.watch(yearsWithDataProvider);
    final today = ref.watch(wrapTodayProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Your years')),
      body: switch (years) {
        AsyncData(:final value) when value.isEmpty => const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Your years show here once you have transactions.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
        AsyncData(:final value) => ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (final year in value)
              ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: Text(
                  year == today.year && today.month < 12
                      ? 'Your $year so far'
                      : 'Your $year',
                ),
                subtitle: Text(
                  year == today.year ? 'Play your story' : 'Replay your story',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(AppRoutes.yourYear(year)),
              ),
          ],
        ),
        AsyncError() => const Center(child: Text('Could not read your years.')),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

/// The Home card for "Your year", from December 1 to January 31.
class YourYearHomeCard extends ConsumerWidget {
  const YourYearHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = ref.watch(wrapYearProvider);
    if (year == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primaryContainer,
      child: ListTile(
        leading: Icon(Icons.auto_awesome, color: scheme.onPrimaryContainer),
        title: Text(
          'Your $year',
          style: TextStyle(
            color: scheme.onPrimaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          'Your year in money, as a story',
          style: TextStyle(color: scheme.onPrimaryContainer),
        ),
        trailing: Icon(Icons.play_arrow, color: scheme.onPrimaryContainer),
        onTap: () => context.push(AppRoutes.yourYear(year)),
      ),
    );
  }
}

/// The Insights row that opens "Your years", all year round.
class YourYearsTile extends StatelessWidget {
  const YourYearsTile({super.key});

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.auto_awesome_outlined),
      title: const Text('Your years'),
      subtitle: const Text('Look back on any year as a story'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(AppRoutes.yourYears),
    ),
  );
}

/// Opens this year's story by itself, once, on the first open in
/// December. Called from the app's shell, so never over the lock screen or
/// setup.
void openYourYearOnce(BuildContext context, WidgetRef ref) {
  ref.listen(wrapOpensItselfProvider, (_, next) {
    if (next case AsyncData(value: final year?)) {
      ref.read(wrapSeenProvider.notifier).markSeen(year);
      context.push(AppRoutes.yourYear(year));
    }
  });
}

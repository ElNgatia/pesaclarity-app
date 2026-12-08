// The foss build's stand-in for
// lib/src/features/app_status/presentation/shorebird_patch_banner.dart,
// copied over it by tool/prepare_foss.sh: F-Droid builds get no Shorebird
// package and never check for patches.
import 'package:material_ui/material_ui.dart';

class ShorebirdPatchBanner extends StatelessWidget {
  const ShorebirdPatchBanner({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

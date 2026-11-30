import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/app_sheet.dart';
import '../../../theme/pesa_colors.dart';
import '../application/profile_photo.dart';

/// The profile photo in a circle of [radius], drawn from a copy decoded at
/// the size it shows; [fallback] (initials or an icon) when there is none.
///
/// Only for the person's own places: Profile, Home's profile button and the
/// Personal row in Your spaces. Never in a shared space, a receipt, an
/// invoice, a PDF or the lock screen.
class ProfilePhotoAvatar extends ConsumerWidget {
  const ProfilePhotoAvatar({
    super.key,
    required this.radius,
    required this.fallback,
  });

  final double radius;
  final Widget fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = ref.watch(profilePhotoProvider).value;
    if (photo == null) return fallback;
    return photoCircle(context, photo, radius);
  }
}

/// [photo] in a circle of [radius].
Widget photoCircle(BuildContext context, Uint8List photo, double radius) {
  final pixels = (radius * 2 * MediaQuery.devicePixelRatioOf(context)).ceil();
  return CircleAvatar(
    radius: radius,
    backgroundColor: PesaColors.of(context).border,
    backgroundImage: ResizeImage(
      MemoryImage(photo),
      width: pixels,
      height: pixels,
    ),
  );
}

/// [avatar] with a camera badge at its foot; tapping either opens the
/// photo sheet.
class PhotoBadgeButton extends StatelessWidget {
  const PhotoBadgeButton({
    super.key,
    required this.avatar,
    required this.hasPhoto,
  });

  final Widget avatar;
  final bool hasPhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    return Semantics(
      button: true,
      label: hasPhoto ? 'Change profile photo' : 'Add a profile photo',
      excludeSemantics: true,
      child: InkResponse(
        key: const Key('profile-photo'),
        onTap: () => showProfilePhotoSheet(context),
        radius: 36,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(left: 4, top: 4, child: avatar),
              Positioned(
                right: -4,
                bottom: -4,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.border),
                  ),
                  child: Icon(
                    Icons.photo_camera_outlined,
                    size: 16,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Take, choose, change or remove the profile photo.
Future<void> showProfilePhotoSheet(BuildContext context) => showAppSheet<void>(
  context: context,
  builder: (_) => const ProfilePhotoSheet(),
);

class ProfilePhotoSheet extends ConsumerWidget {
  const ProfilePhotoSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final photo = ref.watch(profilePhotoProvider).value;
    final controller = ref.read(profilePhotoProvider.notifier);

    Future<void> pick(PhotoSource source) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await controller.pick(source);
      } on Object {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('That photo could not be used. Try another.'),
          ),
        );
      }
    }

    Future<void> remove() async {
      final navigator = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      await controller.remove();
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Photo removed from this phone')),
      );
    }

    return SheetBody(
      title: 'Profile photo',
      children: [
        if (photo != null) ...[
          Center(
            child: ExcludeSemantics(child: photoCircle(context, photo, 52)),
          ),
          const SizedBox(height: 16),
        ],
        Card(
          child: Column(
            children: [
              ListTile(
                key: const Key('photo-take'),
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Take a photo'),
                onTap: () => pick(PhotoSource.camera),
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('photo-choose'),
                leading: const Icon(Icons.image_outlined),
                title: Text(
                  photo == null
                      ? 'Choose from this phone'
                      : 'Choose another photo',
                ),
                onTap: () => pick(PhotoSource.phone),
              ),
              if (photo != null) ...[
                const Divider(height: 1),
                ListTile(
                  key: const Key('photo-initials'),
                  leading: const Icon(Icons.close),
                  title: const Text('Use my initials'),
                  onTap: remove,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Kept on this phone only, never sent to our server or to a shared '
          'space. It goes in your encrypted backup.',
          style: theme.textTheme.bodyMedium!.copyWith(
            color: PesaColors.of(context).textMuted,
          ),
        ),
      ],
    );
  }
}

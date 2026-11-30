// The profile photo's places and sheet: Profile's top card, Home's profile
// button in Personal only, and Use my initials.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/home/presentation/home_screen.dart';
import 'package:pesaclarity/src/features/profile/presentation/profile_photo_widgets.dart';
import 'package:pesaclarity/src/features/profile/presentation/profile_screen.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../helpers/test_app.dart';
import '../../screenshots/profile_photo_screens_test.dart';

Widget _app(Widget home) => MaterialApp(theme: AppTheme.light, home: home);

bool _showsPhoto(WidgetTester tester) => tester
    .widgetList<CircleAvatar>(find.byType(CircleAvatar))
    .any((a) => a.backgroundImage is ResizeImage);

void main() {
  testAppWidgets('Profile shows the photo with a camera badge', (tester) async {
    await pumpWithPhoto(tester, const ProfileScreen(), wrap: _app);
    expect(_showsPhoto(tester), isTrue);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Change profile photo',
      ),
      findsOneWidget,
    );
    final image =
        tester
                .widgetList<CircleAvatar>(find.byType(CircleAvatar))
                .firstWhere((a) => a.backgroundImage is ResizeImage)
                .backgroundImage!
            as ResizeImage;
    // Drawn from a copy decoded at the size it shows.
    expect(image.width, lessThanOrEqualTo(56 * 3));
  });

  testAppWidgets('Use my initials removes the photo at once', (tester) async {
    await pumpWithPhoto(tester, const ProfileScreen(), wrap: _app);
    await openPhotoSheet(tester);
    expect(find.text('Choose another photo'), findsOneWidget);
    await tester.tap(find.byKey(const Key('photo-initials')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePhotoSheet), findsNothing);
    expect(find.text('Photo removed from this phone'), findsOneWidget);
    expect(_showsPhoto(tester), isFalse);
    expect(find.text('WO'), findsOneWidget);
    await openPhotoSheet(tester);
    expect(find.text('Choose from this phone'), findsOneWidget);
    expect(find.text('Use my initials'), findsNothing);
  });

  testAppWidgets("Home's profile button shows it in Personal", (tester) async {
    await pumpWithPhoto(tester, const HomeScreen(), wrap: _app);
    expect(_showsPhoto(tester), isTrue);
  });

  testAppWidgets('never on Home in another space', (tester) async {
    await pumpWithPhoto(
      tester,
      const HomeScreen(),
      wrap: _app,
      overrides: [
        activeSpaceProvider.overrideWithValue(
          const Space(id: 'home1', name: 'Home', kind: SpaceKind.household),
        ),
      ],
    );
    expect(_showsPhoto(tester), isFalse);
  });
}

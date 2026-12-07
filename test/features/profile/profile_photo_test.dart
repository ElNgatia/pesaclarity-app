// The profile photo is kept small in Personal's encrypted database: it goes
// into the encrypted backup, goes with Delete all my data, and never into
// what a shared space sends. Made-up pictures only.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pesaclarity/src/data/database/connection.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/documents_repository.dart';
import 'package:pesaclarity/src/data/repositories/share_triggers.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/backup/application/backup_providers.dart';
import 'package:pesaclarity/src/features/documents/application/document_providers.dart';
import 'package:pesaclarity/src/features/profile/application/profile_photo.dart';
import 'package:pesaclarity/src/features/security/application/storage_way_out.dart';
import 'package:pesaclarity/src/features/spaces/application/space_manager.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/features/spaces/data/space_files.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../helpers/share_phones.dart';
import '../../helpers/spaces_harness.dart';

final _now = DateTime.utc(2026, 11, 20, 9);

/// A made-up [width] × [height] picture: a gradient with a block of
/// colour, as a PNG.
Future<Uint8List> _picture(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final rect = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset.zero,
        ui.Offset(width.toDouble(), height.toDouble()),
        const [ui.Color(0xFFD9C3A5), ui.Color(0xFF2E4A62)],
      ),
  );
  canvas.drawCircle(
    ui.Offset(width / 2, height / 2),
    height / 4,
    ui.Paint()..color = const ui.Color(0xFF8A5A3B),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

Future<(int, int)> _size(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  return (image.width, image.height);
}

class _Picker implements DocumentPicker {
  _Picker(this.photo);

  Uint8List? photo;
  var camera = 0;
  var phone = 0;

  PickedDocument? get _doc => photo == null
      ? null
      : PickedDocument(
          name: 'IMG_0001.jpg',
          mimeType: 'image/png',
          bytes: photo!,
        );

  @override
  Future<PickedDocument?> takePhoto() async {
    camera++;
    return _doc;
  }

  @override
  Future<PickedDocument?> pickImage() async {
    phone++;
    return _doc;
  }

  @override
  Future<List<PickedDocument>> pickDocuments() async => const [];
}

class _Restarter implements AppRestarter {
  var restarted = false;

  @override
  Future<void> restart() async => restarted = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a large photo is cropped to its centre square and kept small',
    () async {
      final big = await _picture(3000, 2000);
      final small = await shrinkPhoto(big);
      expect(await _size(small), (profilePhotoSize, profilePhotoSize));
      expect(small.length, lessThan(big.length));
      expect(small.length, lessThan(300 * 1024));
      // A picture already smaller is cropped, never made larger.
      expect(await _size(await shrinkPhoto(await _picture(300, 400))), (
        300,
        300,
      ));
    },
  );

  group('kept in Personal', () {
    late ProviderContainer c;
    late Directory dir;
    late _Picker picker;

    setUp(() async {
      picker = _Picker(await _picture(2400, 1800));
      (c, dir) = await spacesOnFiles(
        clock: () => _now,
        overrides: [
          documentPickerProvider.overrideWithValue(picker),
          appRestarterProvider.overrideWithValue(_Restarter()),
        ],
      );
      // Erasing everything clears the phone's secure storage too.
      const secure = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(secure, (call) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(secure, null));
    });

    Future<Uint8List?> stored() async =>
        (await c
                .read(personalDocumentsRepositoryProvider)
                .file(profilePhotoKind))
            ?.bytes;

    test('taken or chosen, the stored photo is small', () async {
      expect(await c.read(profilePhotoProvider.future), isNull);
      expect(
        await c.read(profilePhotoProvider.notifier).pick(PhotoSource.camera),
        isTrue,
      );
      expect(picker.camera, 1);
      final kept = await stored();
      expect(await _size(kept!), (512, 512));
      expect(kept.length, lessThan(300 * 1024));
      expect(c.read(profilePhotoProvider).value, kept);

      await c.read(profilePhotoProvider.notifier).pick(PhotoSource.phone);
      expect(picker.phone, 1);
      // One photo at a time.
      final db = c.read(personalDatabaseProvider);
      expect(await db.select(db.documentFiles).get(), hasLength(1));
    });

    test('backing out keeps what was there', () async {
      picker.photo = null;
      expect(
        await c.read(profilePhotoProvider.notifier).pick(PhotoSource.camera),
        isFalse,
      );
      expect(await stored(), isNull);
    });

    test('kept in Personal while another space is open', () async {
      final shop = await c
          .read(spacesProvider.notifier)
          .add('Test Shop', SpaceKind.business);
      await c.read(activeSpaceIdProvider.notifier).switchTo(shop);
      await c
          .read(profilePhotoProvider.notifier)
          .keep(await _picture(800, 800));
      final personal = c.read(personalDatabaseProvider);
      expect(await personal.select(personal.documentFiles).get(), hasLength(1));
      final open = c.read(appDatabaseProvider);
      expect(await open.select(open.documentFiles).get(), isEmpty);
    });

    test('Use my initials removes it at once', () async {
      await c.read(profilePhotoProvider.notifier).pick(PhotoSource.camera);
      await c.read(profilePhotoProvider.notifier).remove();
      expect(c.read(profilePhotoProvider).value, isNull);
      expect(await stored(), isNull);
    });

    test('it is in the backup snapshot', () async {
      await c.read(profilePhotoProvider.notifier).pick(PhotoSource.camera);
      final kept = await stored();
      final work = await Directory(p.join(dir.path, 'snap')).create();
      final snapshot = await c
          .read(localDataStoreProvider)
          .snapshot(work, space: personalSpaceId);
      final copy = sqlite3.open(snapshot.file.path);
      addTearDown(copy.close);
      applyCipherKey(copy, snapshot.keyHex);
      final rows = copy.select(
        'SELECT bytes FROM document_files WHERE kind = ?',
        [profilePhotoKind],
      );
      expect(rows, hasLength(1));
      expect(rows.single['bytes'], kept);
    });

    /// After [erase], nothing of the database that held the photo is
    /// left, and opened again, as the app does after setup, there is none.
    Future<void> expectErasedBy(Future<void> Function() erase) async {
      await c.read(profilePhotoProvider.notifier).pick(PhotoSource.camera);
      expect(await stored(), isNotNull);
      await erase();
      final left = dir
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => p.basename(f.path))
          .where((n) => n.endsWith('.db') || n.contains('.db-'));
      expect(left, isEmpty);
      // The erase holds new connections until the app starts again, which
      // brings a new lock.
      c.invalidate(databaseFileLockProvider);
      c.invalidate(personalDatabaseProvider);
      c.invalidate(appDatabaseProvider);
      c.invalidate(profilePhotoProvider);
      expect(await c.read(profilePhotoProvider.future), isNull);
    }

    test('Delete all my data erases it', () async {
      await expectErasedBy(
        () => c
            .read(spaceManagerProvider)
            .deleteEverything(deleteOnline: false, deleteSignIn: false),
      );
    });

    test('Start again erases it', () async {
      await expectErasedBy(() => c.read(storageWayOutProvider).startAgain());
      expect((c.read(appRestarterProvider) as _Restarter).restarted, isTrue);
    });
  });

  test('it is absent from share changes', () async {
    expect(shareTables.values, isNot(contains('document_files')));
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    await me.account('Cash box');
    await share(me, {jane: ShareRole.member});
    Future<(int, int)> counts() async => (
      (await me.db
              .customSelect('SELECT COUNT(*) AS n FROM share_dirty')
              .getSingle())
          .read<int>('n'),
      (await me.db
              .customSelect('SELECT COUNT(*) AS n FROM share_changes')
              .getSingle())
          .read<int>('n'),
    );
    final before = await counts();
    // Even in a shared space's database, a photo adds no change to send.
    await DriftDocumentsRepository(me.db).putFile(
      profilePhotoKind,
      name: 'Profile photo.png',
      mimeType: 'image/png',
      bytes: await shrinkPhoto(await _picture(600, 600)),
      at: _now,
    );
    expect(await counts(), before);
    me.now += 1000;
    await me.sendTo(jane);
    expect(await jane.db.select(jane.db.documentFiles).get(), isEmpty);
  });
}

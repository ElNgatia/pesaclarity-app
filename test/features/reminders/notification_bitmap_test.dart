import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pesaclarity/src/features/reminders/data/notification_bitmap.dart';

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF00AA55),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<(int, int)> _size(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  return (image.width, image.height);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a large photo comes out no bigger than the limit, same shape',
    () async {
      final bitmap = await notificationBitmap(
        await _png(4000, 3000),
        maxSide: bigPictureMaxSide,
      );
      expect(await _size(bitmap.data), (1024, 768));
    },
  );

  test('a small image is not enlarged', () async {
    final bitmap = await notificationBitmap(
      await _png(100, 50),
      maxSide: largeIconMaxSide,
    );
    expect(await _size(bitmap.data), (100, 50));
  });

  test('bytes that are not an image are a clear error', () {
    expect(
      notificationBitmap(Uint8List.fromList([1, 2, 3]), maxSide: 256),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('notification images go through notificationBitmap only', () {
    final helper = p.join(
      'lib',
      'src',
      'features',
      'reminders',
      'data',
      'notification_bitmap.dart',
    );
    final pattern = RegExp(
      r'FilePathAndroidBitmap|DrawableResourceAndroidBitmap|'
      r'BigPictureStyleInformation|largeIcon\s*:|ByteArrayAndroidBitmap\(',
    );
    final others = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.path != helper &&
            f.readAsStringSync().contains(pattern))
          f.path,
    ];
    expect(others, isEmpty, reason: 'use notificationBitmap');
  });
}

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// The longest side Android shows for a notification's large icon.
const largeIconMaxSide = 256;

/// The longest side Android shows for a big picture.
const bigPictureMaxSide = 1024;

/// The only way to give a notification an image: [bytes] decoded in Dart and
/// scaled down so its longest side is at most [maxSide], never enlarged, then
/// re-encoded as PNG. The plugin decodes notification images on Android with
/// BitmapFactory at full size, so it must only ever see small ones.
///
/// Throws an [ArgumentError] if [bytes] is not an image.
Future<ByteArrayAndroidBitmap> notificationBitmap(
  Uint8List bytes, {
  required int maxSide,
}) async {
  final ui.ImmutableBuffer buffer;
  final ui.ImageDescriptor descriptor;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
  } on Exception catch (e) {
    throw ArgumentError.value(bytes, 'bytes', 'not an image ($e)');
  }
  final w = descriptor.width, h = descriptor.height;
  final scale = maxSide / (w > h ? w : h);
  final codec = await descriptor.instantiateCodec(
    targetWidth: scale < 1 ? (w * scale).round().clamp(1, maxSide) : w,
    targetHeight: scale < 1 ? (h * scale).round().clamp(1, maxSide) : h,
  );
  final frame = await codec.getNextFrame();
  final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
  frame.image.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return ByteArrayAndroidBitmap(png!.buffer.asUint8List());
}

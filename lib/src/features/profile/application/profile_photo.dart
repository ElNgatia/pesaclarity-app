import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/documents_repository.dart';
import '../../documents/application/document_providers.dart';

/// The side of the square the profile photo is kept at, in pixels.
const profilePhotoSize = 512;

/// The kind the photo is kept under among Personal's files.
const profilePhotoKind = 'profilePhoto';

/// [bytes] (a JPEG or PNG) cropped to its centre square and shrunk to at
/// most [size] pixels a side, as a PNG. Only the shrunk picture is decoded
/// in full, so a large camera photo never sits in memory at full size.
Future<Uint8List> shrinkPhoto(
  Uint8List bytes, {
  int size = profilePhotoSize,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final (w, h) = (descriptor.width, descriptor.height);
  descriptor.dispose();
  buffer.dispose();
  // Scale so the shorter side is [size] (never larger than it was).
  final scale = math.min(1.0, size / math.min(w, h));
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: math.max(1, (w * scale).round()),
    targetHeight: math.max(1, (h * scale).round()),
  );
  final frame = await codec.getNextFrame();
  codec.dispose();
  final image = frame.image;
  final side = math.min(image.width, image.height);
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    ui.Rect.fromLTWH(
      ((image.width - side) / 2).floorToDouble(),
      ((image.height - side) / 2).floorToDouble(),
      side.toDouble(),
      side.toDouble(),
    ),
    ui.Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  image.dispose();
  final square = await recorder.endRecording().toImage(side, side);
  final png = await square.toByteData(format: ui.ImageByteFormat.png);
  square.dispose();
  return png!.buffer.asUint8List();
}

/// Where a new profile photo comes from.
enum PhotoSource { camera, phone }

/// The profile photo: kept small in Personal's encrypted database, so it
/// goes into the encrypted backup and goes with Delete all my data. It is
/// never shared: Personal is never a shared space, and its files are not
/// among what a shared space sends. Null when there is none.
class ProfilePhotoController extends AsyncNotifier<Uint8List?> {
  @override
  Future<Uint8List?> build() async =>
      (await ref
              .watch(personalDocumentsRepositoryProvider)
              .file(profilePhotoKind))
          ?.bytes;

  /// Takes or chooses a photo and keeps it, shrunk. False when the person
  /// backed out.
  Future<bool> pick(PhotoSource source) async {
    final picker = ref.read(documentPickerProvider);
    final picked = switch (source) {
      PhotoSource.camera => await picker.takePhoto(),
      PhotoSource.phone => await picker.pickImage(),
    };
    if (picked == null) return false;
    await keep(picked.bytes);
    return true;
  }

  /// Keeps [bytes] as the photo, shrunk.
  Future<void> keep(Uint8List bytes) async {
    final small = await shrinkPhoto(bytes);
    await ref
        .read(personalDocumentsRepositoryProvider)
        .putFile(
          profilePhotoKind,
          name: 'Profile photo.png',
          mimeType: 'image/png',
          bytes: small,
          at: ref.read(clockProvider)(),
        );
    state = AsyncData(small);
  }

  /// Removes the photo from this phone; initials show again.
  Future<void> remove() async {
    await ref
        .read(personalDocumentsRepositoryProvider)
        .removeFile(profilePhotoKind);
    state = const AsyncData(null);
  }
}

final profilePhotoProvider =
    AsyncNotifierProvider<ProfilePhotoController, Uint8List?>(
      ProfilePhotoController.new,
    );

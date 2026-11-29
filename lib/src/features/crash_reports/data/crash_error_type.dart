import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

/// The kind of error, from the fixed list. [RangeError] is checked before
/// [ArgumentError], which it extends.
String errorTypeOf(Object error) => switch (error) {
  TypeError() => 'TypeError',
  StateError() => 'StateError',
  RangeError() => 'RangeError',
  ArgumentError() => 'ArgumentError',
  FormatException() => 'FormatException',
  SqliteException() => 'SqliteException',
  TimeoutException() => 'TimeoutException',
  FileSystemException() => 'FileSystemException',
  PlatformException() => 'PlatformException',
  _ => 'Other',
};

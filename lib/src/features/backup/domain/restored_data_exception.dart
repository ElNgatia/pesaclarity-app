/// Why a decrypted backup cannot replace the data on this phone.
final class RestoredDataException implements Exception {
  const RestoredDataException(this.message);

  final String message;

  @override
  String toString() => 'RestoredDataException: $message';
}

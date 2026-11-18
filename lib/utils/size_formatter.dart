/// Formats a byte count as the short size shown for a model download.
///
/// Decimal units are used so the value matches the size published by the
/// download host (924455968 -> "924 MB", 1708582752 -> "1.71 GB"). This is the
/// only place a model size may be turned into display text.
String formatModelSize(int bytes) {
  const int bytesPerMb = 1000 * 1000;
  const int bytesPerGb = 1000 * bytesPerMb;
  if (bytes >= bytesPerGb) {
    final value = (bytes / bytesPerGb).toStringAsFixed(2);
    return '${_trimTrailingZeros(value)} GB';
  }
  if (bytes >= bytesPerMb) {
    return '${(bytes / bytesPerMb).round()} MB';
  }
  return '${(bytes / 1000).round()} KB';
}

String _trimTrailingZeros(String value) =>
    value.contains('.') ? value.replaceFirst(RegExp(r'\.?0+$'), '') : value;

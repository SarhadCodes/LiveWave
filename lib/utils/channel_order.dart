/// Reads a channel sort number from admin text or a Firestore value.
///
/// Accepts whole numbers, decimals (`12.0`), and Arabic or Persian digits.
/// Returns null when the value is empty or not a number, so callers do not
/// silently replace it with 999.
int? parseChannelOrder(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.round();

  var normalized = _asciiDigits(value.toString()).trim().replaceAll(',', '');
  if (normalized.endsWith('.')) {
    normalized = normalized.substring(0, normalized.length - 1).trim();
  }
  if (normalized.isEmpty) return null;

  final asInt = int.tryParse(normalized);
  if (asInt != null) return asInt;

  final asNum = num.tryParse(normalized);
  return asNum?.round();
}

String _asciiDigits(String raw) {
  const arabic = '٠١٢٣٤٥٦٧٨٩';
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    final char = String.fromCharCode(rune);
    final arabicIndex = arabic.indexOf(char);
    if (arabicIndex >= 0) {
      buffer.write(arabicIndex);
      continue;
    }
    final persianIndex = persian.indexOf(char);
    if (persianIndex >= 0) {
      buffer.write(persianIndex);
      continue;
    }
    buffer.write(char);
  }
  return buffer.toString();
}

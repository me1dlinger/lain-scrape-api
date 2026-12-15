/// Text normalization shared by keyword matching and scoring.
///
/// The App's `normalizeMetadataText` is the reference: fold fullwidth ASCII to
/// halfwidth, trim, lowercase, then collapse runs of whitespace. Nothing else
/// (no simplified/traditional folding, no `feat.` cleanup) belongs to v1.
String normalizeMetadataText(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000) {
      buffer.write(' ');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer
      .toString()
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');
}

// cf Flutter's `foundation/unicode.dart` for bidi related characters
class UniChars {
  static const noBreakSpace = '\u00A0';
  static const multiplicationSign = '\u00D7'; // ×
  static const emDash = '\u2014'; // —
  static const bullet = '\u2022'; // •
  static const ratio = '\u2236'; // ∶
  static const whiteMediumStar = '\u2B50'; // ⭐
}

class UniCodes {
  // invisible characters
  static const invisible = _bidi;
  static const _bidi = {lrm, rlm, alm, lre, rle, pdf, lro, rlo, lri, rli, fsi, pdi};

  // Block: Basic Latin
  static const latinCapitalLetterA = 0x0041;

  // Block: Arabic
  static const alm = 0x061C;

  // Block: General Punctuation
  static const lrm = 0x200E;
  static const rlm = 0x200F;
  static const lre = 0x202A;
  static const rle = 0x202B;
  static const pdf = 0x202C;
  static const lro = 0x202D;
  static const rlo = 0x202E;
  static const lri = 0x2066;
  static const rli = 0x2067;
  static const fsi = 0x2068;
  static const pdi = 0x2069;

  // Block: Enclosed Alphanumeric Supplement
  static const regionalIndicatorSymbolLetterA = 0x1F1E6;

  // Block: Miscellaneous Symbols and Pictographs
  static const wavingBlackFlag = 0x1F3F4;

  // Block: Tags
  static const tagLatinSmallLetterA = 0xE0061;
  static const cancelTag = 0xE007F;
}

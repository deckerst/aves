import 'package:aves/ref/unicode.dart';
import 'package:aves/theme/colors.dart';
import 'package:aves/widgets/common/fx/borders.dart';
import 'package:material_ui/material_ui.dart';

class AText {
  static const separator = ' ${UniChars.bullet} ';
  static const resolutionSeparator = ' ${UniChars.multiplicationSign} ';
  static const valueNotAvailable = UniChars.emDash;

  static List<InlineSpan> buildInvisibleCodeAwareTextSpans({
    required BuildContext context,
    required String text,
    TextStyle? style,
  }) {
    final effectiveStyle = style ?? DefaultTextStyle.of(context).style;

    final spans = <InlineSpan>[];
    void _addVisibleSpan(List<int> codes) {
      spans.add(
        TextSpan(
          text: String.fromCharCodes(codes),
          style: effectiveStyle,
        ),
      );
    }

    void _addInvisibleSpan(int code) {
      spans.add(
        WidgetSpan(
          alignment: .middle,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              border: AvesBorder.border(context),
              borderRadius: const BorderRadius.all(Radius.circular(4)),
            ),
            child: Text(
              'U+${code.toRadixString(16).toUpperCase()}',
              style: effectiveStyle.copyWith(color: AColors.warning),
            ),
          ),
        ),
      );
    }

    final visibleCodes = <int>[];
    visibleCodes.add(UniCodes.fsi);
    text.codeUnits.forEach((code) {
      if (UniCodes.invisible.contains(code)) {
        if (visibleCodes.isNotEmpty) {
          _addVisibleSpan(visibleCodes);
          visibleCodes.clear();
        }
        _addInvisibleSpan(code);
      } else {
        visibleCodes.add(code);
      }
    });
    visibleCodes.add(UniCodes.pdi);
    _addVisibleSpan(visibleCodes);

    return spans;
  }
}

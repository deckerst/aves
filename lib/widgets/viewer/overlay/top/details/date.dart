import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/theme/format.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/theme/text.dart';
import 'package:aves/widgets/viewer/multipage/controller.dart';
import 'package:aves/widgets/viewer/overlay/top/details/details.dart';
import 'package:material_ui/material_ui.dart';

class const OverlayDateRow({
  super.key,
  required final AvesEntry entry,
  required final MultiPageController? multiPageController,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final locale = settings.avesLocale;
    final use24hour = MediaQuery.alwaysUse24HourFormatOf(context);

    final date = entry.bestDate;
    final dateText = date != null ? formatDateTime(date, locale, use24hour) : AText.valueNotAvailable;
    final resolutionText = entry.isSvg
        ? entry.aspectRatioText
        : entry.getResolutionText(locale);

    final icon = Icon(
      AIcons.date,
      size: ViewerDetailOverlayContent.iconSize,
      shadows: ViewerDetailOverlayContent.shadows(context),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // The date/time and the resolution share the row in a 3:2 ratio.
        // With a large font scale (or a narrow row), the date/time no longer
        // fits in its share and gets faded out, hiding the minutes.
        // In that case, stack the resolution below the date/time so that
        // both get the full row width.
        final textWidth = constraints.maxWidth - ViewerDetailOverlayContent.iconSize - ViewerDetailOverlayContent.iconPadding;
        final stack = textWidth.isFinite && (_textWidth(context, dateText) > textWidth * 3 / 5 || _textWidth(context, resolutionText) > textWidth * 2 / 5);
        if (stack) {
          return Row(
            crossAxisAlignment: .start,
            children: [
              icon,
              const SizedBox(width: ViewerDetailOverlayContent.iconPadding),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Text(
                      dateText,
                      softWrap: true,
                      maxLines: 2,
                    ),
                    Text(
                      resolutionText,
                      softWrap: true,
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        return Row(
          children: [
            icon,
            const SizedBox(width: ViewerDetailOverlayContent.iconPadding),
            Expanded(flex: 3, child: Text(dateText)),
            Expanded(flex: 2, child: Text(resolutionText)),
          ],
        );
      },
    );
  }

  double _textWidth(BuildContext context, String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

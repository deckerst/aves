import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/multipage.dart';
import 'package:aves/theme/text.dart';
import 'package:aves/widgets/viewer/multipage/controller.dart';
import 'package:material_ui/material_ui.dart';

class const OverlayPositionTitleRow({
  super.key,
  required final AvesEntry entry,
  required final String? collectionPosition,
  required final MultiPageController? multiPageController,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final _title = entry.bestTitle;

    Text _toText({String? pagePosition}) {
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: [
                if (collectionPosition != null) collectionPosition,
                ?pagePosition,
                if (_title != null) '',
              ].join(AText.separator),
            ),
            if (_title != null)
              ...AText.buildInvisibleCodeAwareTextSpans(
                context: context,
                text: _title,
              ),
          ],
        ),
      );
    }

    if (multiPageController == null) return _toText();

    return StreamBuilder<MultiPageInfo?>(
      stream: multiPageController!.infoStream,
      builder: (context, _) {
        final multiPageInfo = multiPageController!.info;
        String? pagePosition;
        if (multiPageInfo != null) {
          // page count may be 0 when we know an entry to have multiple pages
          // but fail to get information about these pages
          final pageCount = multiPageInfo.pageCount;
          if (pageCount > 0) {
            final page = multiPageInfo.getById(entry.pageId ?? entry.id) ?? multiPageInfo.defaultPage;
            pagePosition = '${(page?.index ?? 0) + 1}/$pageCount';
          }
        }
        return _toText(pagePosition: pagePosition);
      },
    );
  }
}

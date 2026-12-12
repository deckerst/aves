import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/common/basic/draggable_scrollbar/scrollbar.dart';
import 'package:aves/widgets/common/identity/aves_page_bar.dart';
import 'package:material_ui/material_ui.dart';

class AvesScrollThumb {
  static const thumbSize = Size.square(kMinInteractiveDimension);

  static ScrollThumbBuilder builder(BuildContext context) {
    final iconColor = Theme.of(context).bottomNavigationBarTheme.unselectedIconTheme?.color;
    final scrollThumb = SizedBox.fromSize(
      size: thumbSize,
      child: Align(
        alignment: .centerEnd,
        child: AvesPageBar(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          builder: (context, child) => child!,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: IconTheme.merge(
              data: IconThemeData(
                size: 16,
                color: iconColor,
              ),
              child: const Column(
                mainAxisAlignment: .center,
                children: [
                  Icon(AIcons.up),
                  Icon(AIcons.down),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return (thumbAnimation, labelAnimation, height, {labelText}) {
      return DraggableScrollbar.buildScrollThumbAndLabel(
        scrollThumb: scrollThumb,
        thumbAnimation: thumbAnimation,
        labelAnimation: labelAnimation,
        labelText: labelText,
      );
    };
  }
}

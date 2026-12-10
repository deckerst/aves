import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves_model/aves_model.dart';
import 'package:material_ui/material_ui.dart';

extension ExtraExplorerActionView on ExplorerAction {
  String getText(BuildContext context) {
    final l10n = context.l10n;
    return switch (this) {
      .addShortcut => l10n.collectionActionAddShortcut,
      .setHome => l10n.collectionActionSetHome,
      .hide => l10n.chipActionHide,
      .map => l10n.menuActionMap,
      .slideshow => l10n.menuActionSlideshow,
      .stats => l10n.menuActionStats,
    };
  }

  Widget getIcon() => Icon(_getIconData());

  IconData _getIconData() {
    return switch (this) {
      .addShortcut => AIcons.addShortcut,
      .setHome => AIcons.home,
      .hide => AIcons.hide,
      .map => AIcons.map,
      .slideshow => AIcons.slideshow,
      .stats => AIcons.stats,
    };
  }
}

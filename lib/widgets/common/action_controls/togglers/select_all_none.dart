import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/common/basic/popup/menu_row.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/identity/buttons/captioned_button.dart';
import 'package:material_ui/material_ui.dart';

class const SelectAllNoneToggler({
  super.key,
  required final int selectableItemCount,
  required final int selectedItemCount,
  final bool isMenuItem = false,
  final FocusNode? focusNode,
  final VoidCallback? onPressed,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final canSelectAll = selectableItemCount == 0 || selectedItemCount < selectableItemCount;
    final icon = Icon(canSelectAll ? AIcons.selected : AIcons.unselected);
    final text = canSelectAll ? context.l10n.menuActionSelectAll : context.l10n.menuActionSelectNone;
    return isMenuItem
        ? MenuRow(
            text: text,
            icon: icon,
          )
        : IconButton(
            icon: icon,
            onPressed: onPressed,
            focusNode: focusNode,
            tooltip: text,
          );
  }
}

class const SelectAllNoneTogglerCaption({
  super.key,
  required final int selectableItemCount,
  required final int selectedItemCount,
  required final bool enabled,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final canSelectAll = selectableItemCount == 0 || selectedItemCount < selectableItemCount;
    return CaptionedButtonText(
      text: canSelectAll ? context.l10n.menuActionSelectAll : context.l10n.menuActionSelectNone,
      enabled: enabled,
    );
  }
}

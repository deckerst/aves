import 'package:aves/widgets/common/bars/bottom_bar/common.dart';
import 'package:material_ui/material_ui.dart';

class const BottomBarPaddingSliver<T>({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: SizedBox(
        height: BottomBarCommon.getBottomPadding(context),
      ),
    );
  }
}

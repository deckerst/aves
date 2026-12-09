import 'package:material_ui/material_ui.dart';

class const InteractiveAppBarTitle({
  super.key,
  final GestureTapCallback? onTap,
  required final Widget child,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    return GestureDetector(
      onTap: onTap,
      // use a `Container` with a dummy color to make it expand
      // so that we can also detect taps around the title `Text`
      child: Container(
        alignment: .centerStart,
        color: Colors.transparent,
        height: textScaler.scale(kToolbarHeight),
        child: child,
      ),
    );
  }
}

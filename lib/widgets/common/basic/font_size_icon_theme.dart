import 'package:flutter/widgets.dart';

// scale icons according to text scale
class const FontSizeIconTheme({
  super.key,
  required final Widget child,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final iconTheme = IconTheme.of(context);
    return IconTheme(
      data: iconTheme.copyWith(
        size: textScaler.scale(iconTheme.size!),
      ),
      child: child,
    );
  }
}

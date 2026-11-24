import 'package:flutter/widgets.dart';

/// Keeps a confirm sheet open while [held], that is while its swap or peg
/// runs: closing it then would look like a failure and invite a second
/// attempt. Unheld, back, a tap outside and a drag down close the sheet.
///
/// Back and a tap outside ask the route first, so [PopScope] stops them. A
/// drag down does not: the modal bottom sheet slides away and pops itself
/// when the drag ends. So while [held], this takes the vertical drags on the
/// sheet before the sheet does, and the sheet never moves.
class ConfirmSheetHold extends StatelessWidget {
  const ConfirmSheetHold({super.key, required this.held, required this.child});

  final bool held;

  /// The whole sheet: the drags it takes are those that start on it.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !held,
      // Always in the tree, so holding the sheet keeps the state below.
      child: GestureDetector(
        // Its margins too, where the sheet would take the drag.
        behavior: HitTestBehavior.opaque,
        // A drag that does nothing is no scroll action to announce.
        excludeFromSemantics: true,
        // Nearer the finger than the sheet's own recognizer, so it wins.
        onVerticalDragStart: held ? (_) {} : null,
        child: child,
      ),
    );
  }
}

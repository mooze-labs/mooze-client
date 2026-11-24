import 'package:flutter/widgets.dart';

import 'protected_content.dart';
import 'protected_screen_gate.dart';

export 'protected_content.dart' show ProtectionMode;

/// A screen that shows or takes the recovery phrase.
///
/// [child] is built only once the platform answered whether screenshots and
/// screen recording are blocked, and the protection lasts as long as the
/// screen (see [ProtectedContent]). Without the protection, [mode] decides:
/// a screen that shows a phrase stays closed, a screen where the user types
/// or scans their own opens under a warning. Every route states its mode.
/// With [showSecurityNotice], a notice comes first, and the protection is
/// claimed once the user acknowledges it.
class SecureScreen extends StatelessWidget {
  const SecureScreen({
    super.key,
    required this.mode,
    required this.child,
    this.showSecurityNotice = false,
  });

  final ProtectionMode mode;

  final Widget child;

  final bool showSecurityNotice;

  @override
  Widget build(BuildContext context) => showSecurityNotice
      ? ProtectedScreenGate(mode: mode, child: child)
      : ProtectedContent(mode: mode, child: child);
}

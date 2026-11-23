import 'package:flutter/widgets.dart';

import 'protected_content.dart';
import 'protected_screen_gate.dart';

/// A screen that shows or takes the recovery phrase.
///
/// [child] is built only once the platform confirmed that screenshots and
/// screen recording are blocked, and the protection lasts as long as the
/// screen (see [ProtectedContent]). With [showSecurityNotice], a notice comes
/// first, and the protection is claimed once the user acknowledges it.
class SecureScreen extends StatelessWidget {
  const SecureScreen({
    super.key,
    required this.child,
    this.showSecurityNotice = false,
  });

  final Widget child;

  final bool showSecurityNotice;

  @override
  Widget build(BuildContext context) => showSecurityNotice
      ? ProtectedScreenGate(child: child)
      : ProtectedContent(child: child);
}

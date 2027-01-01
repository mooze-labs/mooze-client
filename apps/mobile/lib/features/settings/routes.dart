import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/domain/entities/delete_authorization.dart';
import 'package:mooze_mobile/features/referral_input/presentation/screens/referral_input_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/currency_selector_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/delete_wallet_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/developer_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/license_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/fee_settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/node_settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/security_settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/theme_selector_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/language_selector_screen.dart';
import 'package:mooze_mobile/features/support/presentations/srcreens/support_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/terms_and_conditions.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/view_mnemonic.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/visual_effects_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/wallet_deleting/wallet_deleting_screen.dart';
import 'package:mooze_mobile/shared/security/secure_screen.dart';
import 'package:mooze_mobile/shared/widgets/motion/fade_through_page.dart';

final settingsRoutes = [
  GoRoute(path: "/settings", builder: (context, state) => SettingsScreen()),
  GoRoute(
    path: "/settings/delete-wallet",
    builder: (context, state) => DeleteWalletScreen(),
  ),
  // Takes the place of the PIN screen once the delete is confirmed: it
  // rises out of it instead of sliding in, as a step with no way back.
  GoRoute(
    path: "/settings/delete-wallet/deleting",
    pageBuilder: (context, state) => fadeThroughPage(
      context: context,
      state: state,
      child: WalletDeletingScreen(
        authorization: switch (state.extra) {
          final DeleteAuthorization token => token,
          _ => null,
        },
      ),
    ),
  ),
  GoRoute(
    path: '/settings/license',
    builder: (context, state) => LicenseScreen(),
  ),
  GoRoute(
    path: '/settings/terms',
    builder: (context, state) => TermsAndConditionsScreen(),
  ),
  GoRoute(
    path: '/settings/support',
    builder: (context, state) => SupportScreen(),
  ),
  GoRoute(
    path: '/settings/view-mnemonic',
    builder: (context, state) => SecureScreen(
      mode: ProtectionMode.blockOnFailure,
      showSecurityNotice: true,
      child: ViewMnemonicScreen(mnemonic: state.extra as String),
    ),
  ),
  GoRoute(
    path: '/settings/referral',
    builder: (context, state) => ReferralInputScreen(),
  ),
  GoRoute(
    path: '/settings/currency-selector',
    builder: (context, state) => CurrencySelectorScreen(),
  ),

  GoRoute(
    path: '/settings/developer-mode',
    builder: (context, state) => DeveloperScreen(),
  ),
  GoRoute(
    path: '/settings/theme-selector',
    builder: (context, state) => const ThemeSelectorScreen(),
  ),
  GoRoute(
    path: '/settings/visual-effects',
    builder: (context, state) => const VisualEffectsScreen(),
  ),
  GoRoute(
    path: '/settings/language-selector',
    builder: (context, state) => const LanguageSelectorScreen(),
  ),
  GoRoute(
    path: '/settings/node-config',
    builder: (context, state) => const NodeSettingsScreen(),
  ),
  GoRoute(
    path: '/settings/security',
    builder: (context, state) => const SecuritySettingsScreen(),
  ),
  GoRoute(
    path: '/settings/advanced/fees',
    builder: (context, state) => const FeeSettingsScreen(),
  ),
];

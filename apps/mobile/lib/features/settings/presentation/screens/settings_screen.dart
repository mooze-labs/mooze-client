import 'package:mooze_mobile/shared/analytics/analytics_setting.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:mooze_mobile/app/session/auth_prompt_controller.dart';
import 'package:mooze_mobile/features/settings/domain/entities/security_settings_authorization.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/toggle.dart';
import 'package:mooze_mobile/features/settings/presentation/models/settings_structure.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/label_settings.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/section_settings.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_glass_section.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_page_scaffold.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/key_management/providers.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// Whether a change of the biometric preference runs. The switch takes no
  /// tap until it ends: each tap would open another system prompt, which
  /// Android refuses while one is up and iOS replays on its own once the app
  /// is active again, and the end of the extra prompt would drop the flag of
  /// the one still on screen.
  bool _biometricBusy = false;

  /// Called when the user taps the biometric toggle, one change at a time.
  Future<void> _handleBiometricToggle(bool enable) async {
    if (_biometricBusy) return;
    setState(() => _biometricBusy = true);
    try {
      await _changeBiometric(enable);
    } finally {
      if (mounted) setState(() => _biometricBusy = false);
    }
  }

  /// Enabling takes the app PIN first: a forced check, with its lockout and
  /// never the device passcode, whose success issues the single-use
  /// authorization that the setting redeems. The native prompt then confirms
  /// that the biometric works before it is saved. Disabling clears the
  /// preference at once.
  Future<void> _changeBiometric(bool enable) async {
    final biometricService = ref.read(biometricServiceProvider);
    final setting = ref.read(biometricUnlockSettingProvider);
    final t = AppLocalizations.of(context);

    if (enable) {
      final authorization = await _confirmPin();
      if (authorization == null || !mounted) return;

      // Must be biometric-only — otherwise the user could enable the toggle
      // with their device PIN alone, leaving the verify-PIN flow unable to
      // satisfy the next biometric prompt.
      //
      // The auth-prompt flag stops the privacy shield from treating the native
      // dialog's `inactive` as a real backgrounding; `whenComplete` clears it
      // even if the prompt throws.
      final authPrompt = ref.read(authPromptActiveProvider.notifier);
      authPrompt.begin();
      final authResult = await biometricService
          .unlockWithBiometric(reason: t.biometric_auth_reason)
          .run()
          .whenComplete(authPrompt.end);

      if (!mounted) return;

      await authResult.fold(
        (error) async =>
            AppSnackBar.error(context, t.biometric_auth_error(error.message)),
        (authenticated) async {
          if (!authenticated) return;

          final saveResult = await setting.setEnabled(
            true,
            authorization: authorization,
          );

          if (!mounted) return;

          saveResult.fold(
            (error) => AppSnackBar.error(context, t.biometric_save_error),
            (saved) => saved
                ? AppSnackBar.success(context, t.biometric_enabled_success)
                // The authorization ran out while the prompt was up.
                : AppSnackBar.error(context, t.biometric_setup_failed),
          );
        },
      );
    } else {
      final result = await setting.setEnabled(false);

      if (!mounted) return;

      result.fold(
        (error) => AppSnackBar.error(context, t.biometric_disable_error),
        (_) => AppSnackBar.info(context, t.biometric_disabled_info),
      );
    }
  }

  /// Opens the forced PIN check. Completes with the authorization that its
  /// success issues, or null when the user left it.
  Future<SecuritySettingsAuthorization?> _confirmPin() async {
    SecuritySettingsAuthorization? authorization;
    await context.push(
      '/setup/pin/verify',
      extra: VerifyPinArgs(
        onPinConfirmed: () {
          authorization = ref
              .read(securitySettingsAuthorizationProvider.notifier)
              .issue();
          if (mounted) context.pop();
        },
        forceAuth: true,
        canGoBack: true,
      ),
    );
    return authorization;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final isBiometricAvailable = ref.watch(isBiometricAvailableProvider);
    final isBiometricEnabled = ref.watch(isBiometricEnabledProvider);

    // Derived values with safe defaults while the futures resolve.
    final biometricAvailable = isBiometricAvailable.value ?? false;
    final biometricEnabled = isBiometricEnabled.value ?? false;

    return SettingsPageScaffold(
      title: t.settings_title,
      body: SingleChildScrollView(
        child: Column(
          children: [
            // AnalyticsSetting shows nothing when analytics is not set up,
            // so the panel shows only with it.
            if (ref.watch(analyticsProvider).configured)
              const SettingsGlassSection(
                child: AnalyticsSetting(
                  padding: EdgeInsets.symmetric(
                    horizontal: LabelSettings.horizontalPadding,
                    vertical: 4,
                  ),
                ),
              ),
            SectionSettings(
              title: t.settings_section_security,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_view_recovery_phrase,
                  iconSvgPath: 'assets/icons/menu/settings/security_eye.svg',
                  action: Navigation(
                    context: context,
                    rota: '/setup/pin/verify',
                    verifyPinArgs: VerifyPinArgs(
                      onPinConfirmed: () async {
                        // Read at the reveal, never from a cache: the
                        // phrase shown is the one in secure storage now.
                        final seed = await ref
                            .read(mnemonicStoreProvider)
                            .getMnemonic()
                            .run();
                        if (!context.mounted) return;

                        seed.match(
                          (err) {
                            AppSnackBar.error(context, t.seed_fetch_error(err));
                          },
                          (maybeSeed) {
                            maybeSeed.match(
                              () {
                                AppSnackBar.warning(context, t.seed_not_found);
                              },
                              (seedValue) {
                                context.pushReplacement(
                                  '/settings/view-mnemonic',
                                  extra: seedValue,
                                );
                              },
                            );
                          },
                        );
                      },
                      forceAuth: true,
                    ),
                  ),
                ),
                ConfigStructure(
                  title: t.settings_change_pin,
                  iconSvgPath: 'assets/icons/menu/settings/key.svg',
                  action: Navigation(
                    context: context,
                    rota: '/setup/pin/verify',
                    verifyPinArgs: VerifyPinArgs(
                      onPinConfirmed: () {
                        // The new PIN is written only with this token, so
                        // no other way into the route can replace the PIN.
                        final authorization = ref
                            .read(pinChangeAuthorizationProvider.notifier)
                            .issue();
                        context.pushReplacement(
                          '/setup/pin/new',
                          extra: authorization,
                        );
                      },
                      forceAuth: true,
                    ),
                  ),
                ),
                // Only surface the biometric toggle when the device has the
                // necessary hardware.
                if (biometricAvailable)
                  ConfigStructure(
                    title: t.settings_biometric_auth,
                    iconSvgPath: 'assets/icons/menu/settings/biometrics.svg',
                    action: Toggle(
                      value: biometricEnabled,
                      onChange: _biometricBusy ? null : _handleBiometricToggle,
                    ),
                  ),
                ConfigStructure(
                  title: t.settings_security,
                  iconSvgPath: 'assets/icons/menu/settings/security.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/security',
                  ),
                ),
                ConfigStructure(
                  title: t.settings_delete_wallet,
                  iconSvgPath: 'assets/icons/menu/settings/delete_account.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/delete-wallet',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_appearance,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_theme,
                  iconSvgPath: 'assets/icons/menu/settings/theme.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/theme-selector',
                  ),
                ),
                ConfigStructure(
                  title: t.settings_visual_effects,
                  iconSvgPath: 'assets/icons/menu/settings/gauge.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/visual-effects',
                  ),
                ),
                ConfigStructure(
                  title: t.settings_language,
                  iconSvgPath: 'assets/icons/menu/settings/language.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/language-selector',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_currency,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_change_currency,
                  iconSvgPath:
                      'assets/icons/menu/settings/currency_exchange.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/currency-selector',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_account,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_referral_code,
                  iconSvgPath: 'assets/icons/menu/settings/gift.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/referral',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_legal,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_terms,
                  iconSvgPath: 'assets/icons/menu/settings/document.svg',
                  action: Navigation(context: context, rota: '/settings/terms'),
                ),
                ConfigStructure(
                  title: t.settings_license,
                  iconSvgPath: 'assets/icons/menu/settings/gavel.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/license',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_network,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_node_config,
                  iconSvgPath: 'assets/icons/menu/settings/nodes.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/node-config',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_addresses,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_verify_address,
                  iconSvgPath: 'assets/icons/menu/settings/verify.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/address-ownership',
                  ),
                ),
                ConfigStructure(
                  title: t.settings_address_explorer,
                  iconSvgPath: 'assets/icons/menu/settings/address.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/address-explorer',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_advanced,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_fees,
                  iconSvgPath: 'assets/icons/menu/settings/gauge.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/advanced/fees',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_developer,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_logs,
                  iconSvgPath: 'assets/icons/menu/settings/data.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/developer-mode',
                  ),
                ),
              ],
            ),
            SectionSettings(
              title: t.settings_section_help,
              settingsItems: [
                ConfigStructure(
                  title: t.settings_contact_support,
                  iconSvgPath: 'assets/icons/menu/settings/support.svg',
                  action: Navigation(
                    context: context,
                    rota: '/settings/support',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }
}

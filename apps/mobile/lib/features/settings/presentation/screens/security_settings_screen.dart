import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:mooze_mobile/features/settings/domain/entities/security_settings_authorization.dart';
import 'package:mooze_mobile/features/settings/domain/entities/session_lock_timeout.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/toggle.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/label_settings.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_choice_row.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_glass_section.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_page_scaffold.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_switch_row.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Writes one security setting, with the authorization when there is one.
/// Returns whether it wrote.
typedef _SecurityChange =
    Future<bool> Function(SecuritySettingsAuthorization? authorization);

/// Dedicated Security settings screen for the session lock, the privacy shield,
/// and the "Lock After" timeout. The timeout selector is hidden when the
/// session lock is disabled.
class SecuritySettingsScreen extends ConsumerWidget {
  const SecuritySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final sessionLockEnabled = ref.watch(sessionLockEnabledProvider);
    final privacyShieldEnabled = ref.watch(privacyShieldEnabledProvider);
    final timeout = ref.watch(sessionLockTimeoutProvider);
    final devicePasscodeAllowed = ref.watch(devicePasscodeUnlockProvider);

    // The rows have no icons, so the hairlines start at the row text.
    const divider = PanelDivider(indent: LabelSettings.horizontalPadding);

    return SettingsPageScaffold(
      title: t.settings_security,
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsGlassSection(
              title: t.settings_section_security,
              child: Column(
                children: [
                  SettingsSwitchRow(
                    title: t.security_session_lock_title,
                    subtitle: t.security_session_lock_subtitle,
                    toggle: Toggle(
                      value: sessionLockEnabled,
                      onChange: (enabled) => _change(
                        context,
                        ref,
                        (authorization) => ref
                            .read(sessionLockEnabledProvider.notifier)
                            .setEnabled(enabled, authorization: authorization),
                      ),
                    ),
                  ),
                  divider,
                  SettingsSwitchRow(
                    title: t.security_device_passcode_title,
                    subtitle: t.security_device_passcode_subtitle,
                    toggle: Toggle(
                      value: devicePasscodeAllowed,
                      onChange: (allowed) => _change(
                        context,
                        ref,
                        (authorization) => ref
                            .read(devicePasscodeUnlockProvider.notifier)
                            .setAllowed(allowed, authorization: authorization),
                      ),
                    ),
                  ),
                  if (!sessionLockEnabled) ...[
                    divider,
                    SettingsSwitchRow(
                      title: t.security_privacy_shield_title,
                      subtitle: t.security_privacy_shield_subtitle,
                      toggle: Toggle(
                        value: privacyShieldEnabled,
                        onChange: (enabled) => _change(
                          context,
                          ref,
                          (authorization) => ref
                              .read(privacyShieldEnabledProvider.notifier)
                              .setEnabled(
                                enabled,
                                authorization: authorization,
                              ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (sessionLockEnabled)
              SettingsGlassSection(
                title: t.security_lock_after,
                child: Column(
                  children: [
                    for (
                      var i = 0;
                      i < SessionLockTimeout.values.length;
                      i++
                    ) ...[
                      if (i > 0) divider,
                      SettingsChoiceRow(
                        title: _timeoutLabel(t, SessionLockTimeout.values[i]),
                        selected: timeout == SessionLockTimeout.values[i],
                        onTap: () => _change(
                          context,
                          ref,
                          (authorization) => ref
                              .read(sessionLockTimeoutProvider.notifier)
                              .setTimeout(
                                SessionLockTimeout.values[i],
                                authorization: authorization,
                              ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            // The note lines up with the section title.
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SettingsPageScaffold.gutter + LabelSettings.horizontalPadding,
                10,
                SettingsPageScaffold.gutter + LabelSettings.horizontalPadding,
                0,
              ),
              child: Text(
                t.security_weaken_needs_pin,
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.textSecondary,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Applies [change]. A change that raises the protection goes through at
  /// once. One that lowers it is refused without an authorization (the
  /// setting decides which is which), so it takes a forced check first:
  /// the app PIN or the biometric, and the device passcode only while it is
  /// allowed. Allowing it is such a change, made while it is not. The
  /// success issues the single-use authorization the setting redeems.
  /// Leaving the check changes nothing.
  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    _SecurityChange change,
  ) async {
    if (await change(null)) return;
    if (!context.mounted) return;
    context.push(
      '/setup/pin/verify',
      extra: VerifyPinArgs(
        onPinConfirmed: () async {
          final authorization = ref
              .read(securitySettingsAuthorizationProvider.notifier)
              .issue();
          await change(authorization);
          if (context.mounted) context.pop();
        },
        forceAuth: true,
        canGoBack: true,
      ),
    );
  }

  String _timeoutLabel(AppLocalizations t, SessionLockTimeout timeout) =>
      switch (timeout) {
        SessionLockTimeout.immediate => t.security_timeout_immediate,
        SessionLockTimeout.seconds15 => t.security_timeout_15s,
        SessionLockTimeout.seconds30 => t.security_timeout_30s,
        SessionLockTimeout.minute1 => t.security_timeout_1m,
        SessionLockTimeout.minutes5 => t.security_timeout_5m,
      };
}

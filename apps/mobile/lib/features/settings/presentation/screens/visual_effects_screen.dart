import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/settings/domain/entities/visual_effects_setting.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/visual_effects_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/label_divider.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_choice_row.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_glass_section.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_page_scaffold.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

/// Lets the user choose how much glass, blur and shadow the app draws.
class VisualEffectsScreen extends ConsumerWidget {
  const VisualEffectsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final effects = ref.watch(visualEffectsProvider);
    final options = [
      (
        setting: VisualEffectsSetting.automatic,
        title: t.visual_effects_automatic,
        subtitle: effects.slowDevice
            ? t.visual_effects_automatic_light_subtitle
            : t.visual_effects_automatic_subtitle,
      ),
      (
        setting: VisualEffectsSetting.full,
        title: t.visual_effects_full,
        subtitle: t.visual_effects_full_subtitle,
      ),
      (
        setting: VisualEffectsSetting.light,
        title: t.visual_effects_light,
        subtitle: t.visual_effects_light_subtitle,
      ),
    ];

    return SettingsPageScaffold(
      title: t.settings_visual_effects,
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 32),
        child: SettingsGlassSection(
          title: t.settings_section_appearance,
          child: Column(
            children: [
              for (final (index, option) in options.indexed) ...[
                if (index > 0) const LabelDivider(),
                SettingsChoiceRow(
                  title: option.title,
                  subtitle: option.subtitle,
                  selected: effects.setting == option.setting,
                  onTap: () => ref
                      .read(visualEffectsProvider.notifier)
                      .choose(option.setting),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';

import '../providers/outgoing_operations_provider.dart';
import 'send_funds/send_flow_parts.dart';

/// Tells the user that the app found an operation record it cannot read,
/// and leads to support.
///
/// Such a record blocks no spend: nobody can tell what it spent, and
/// holding every spend for good would leave the funds stuck. A payment it
/// hides may look missing, so the user learns where to ask. Support finds
/// a copy of the record on the device.
class UnreadableOperationNotice extends ConsumerWidget {
  const UnreadableOperationNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final found =
        ref.watch(unreadableOperationRecordProvider).valueOrNull ?? false;
    return SizeFadeSwitcher(
      alignment: Alignment.topCenter,
      child: !found
          ? const SizedBox(key: ValueKey('none'), width: double.infinity)
          : Padding(
              key: const ValueKey('unreadable'),
              padding: const EdgeInsets.only(bottom: 16),
              child: SendNotice(
                icon: PixIcons.warning,
                tone: PixTone.warning,
                title: t.ops_unreadable_title,
                message: t.ops_unreadable_body,
                body: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => context.push('/settings/support'),
                    child: Text(t.support_contact_button),
                  ),
                ),
              ),
            ),
    );
  }
}

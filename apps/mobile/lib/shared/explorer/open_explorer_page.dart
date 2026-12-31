import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/links/open_external_link.dart';

import 'explorer_page.dart';
import 'explorer_picker.dart';

/// Opens [page] outside the app, or the same transaction on another
/// explorer when that one does not answer.
Future<void> openExplorerPage(BuildContext context, ExplorerPage page) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final picked = await container.read(explorerPickerProvider).pick(page);
  // The user may leave the screen while the explorers answer.
  if (picked == null || !context.mounted) return;
  await openExternalLink(context, picked.url);
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [url] outside the app, in the browser or in the email app.
///
/// When no app opens it, [fallback] is tried. When nothing opens, the user
/// still leaves with the contact: [copyText] goes to the clipboard, the
/// whole link by default, and [copiedMessage] says so.
Future<void> openExternalLink(
  BuildContext context,
  Uri url, {
  Uri? fallback,
  String? copyText,
  String? copiedMessage,
}) async {
  for (final link in [url, ?fallback]) {
    if (await _opens(link)) return;
  }
  if (!context.mounted) return;
  await Clipboard.setData(ClipboardData(text: copyText ?? '$url'));
  // The user may leave the screen while the link is copied.
  if (!context.mounted) return;
  AppSnackBar.warning(
    context,
    copiedMessage ??
        AppLocalizations.of(context).error_open_browser_link_copied,
  );
}

/// Whether an app of the phone took [link].
Future<bool> _opens(Uri link) async {
  try {
    return await launchUrl(link, mode: LaunchMode.externalApplication);
  } on PlatformException {
    return false;
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [url] outside the app, in the browser or in the email app.
///
/// When no app opens it, the user still leaves with the contact: [copyText]
/// goes to the clipboard, the whole link by default, and [copiedMessage]
/// says so.
Future<void> openExternalLink(
  BuildContext context,
  Uri url, {
  String? copyText,
  String? copiedMessage,
}) async {
  var opened = false;
  try {
    opened = await launchUrl(url, mode: LaunchMode.externalApplication);
  } on PlatformException {
    // No app handles the link: the copy below takes its place.
  }
  if (opened || !context.mounted) return;
  await Clipboard.setData(ClipboardData(text: copyText ?? '$url'));
  // The user may leave the screen while the link is copied.
  if (!context.mounted) return;
  AppSnackBar.warning(
    context,
    copiedMessage ??
        AppLocalizations.of(context).error_open_browser_link_copied,
  );
}

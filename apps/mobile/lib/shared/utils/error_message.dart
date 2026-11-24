import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/exceptions/user_friendly_exception.dart';

/// Converts any thrown object into copy that is safe to show to a user.
///
/// Raw `toString()` output leaks class names, stack fragments and server
/// payloads, and a string can be a core message or Portuguese prose: none
/// is ever shown. The technical text belongs in the logs. A problem of the
/// app's servers reads as the generic "something went wrong": the user is
/// never told that the API or a server failed (product decision). Only a
/// lost connection of the device and a timeout get copy of their own.
String humanizeError(BuildContext context, Object? error) {
  final t = AppLocalizations.of(context);

  if (error == null) return t.error_something_went_wrong;

  // Its user message is fixed Portuguese text: the cause picks the copy.
  if (error is UserFriendlyException) {
    return humanizeError(context, error.originalError);
  }

  if (error is Failure) {
    return switch (error) {
      StorageFailure() => t.error_load_data,
      BootFailure() ||
      SyncFailure() ||
      ServiceFailure() ||
      CredentialFailure() ||
      SessionFailure() ||
      PlatformFailure() ||
      UnexpectedFailure() => t.error_something_went_wrong,
    };
  }

  // The request may have gone through: no "try again".
  if (error is CoreError && error.kind == CoreErrorKind.timeout) {
    return t.error_server_timeout;
  }

  if (error is DioException) {
    return switch (error.type) {
      DioExceptionType.receiveTimeout => t.error_server_timeout,
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout => t.error_no_internet,
      DioExceptionType.badResponse ||
      DioExceptionType.cancel ||
      DioExceptionType.badCertificate ||
      DioExceptionType.unknown => t.error_something_went_wrong,
    };
  }

  if (error is SocketException || error is TimeoutException) {
    return t.error_no_internet;
  }

  // A wrapped socket error still means that the device is offline. Only
  // the type names are read; the text itself is never shown.
  if (error is! String) {
    final text = error.toString();
    if (text.contains('SocketException') ||
        text.contains('Failed host lookup')) {
      return t.error_no_internet;
    }
  }

  return t.error_something_went_wrong;
}

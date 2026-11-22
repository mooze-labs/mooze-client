import 'dart:async';

import 'package:flutter/widgets.dart';

/// Completes once the app is active again, at once when it already is.
///
/// A system prompt of ours (Face ID, the passcode of the device) leaves the
/// app inactive for a while after it closes: about 2.3 s after Face ID on
/// an iPhone, while its panel leaves. A trip to the app switcher in that
/// time posts no event, since the app is inactive already, so nothing can
/// raise a cover for it. A screen that would reveal the wallet after such a
/// prompt waits here instead: the app switcher then shows the unlock screen,
/// and the user, who gets no touch while the app is inactive, loses nothing.
///
/// After [timeout] it completes anyway, so a lifecycle the platform never
/// reports never holds the user on the unlock screen.
Future<void> untilAppResumed({Duration timeout = const Duration(seconds: 10)}) {
  final state = WidgetsBinding.instance.lifecycleState;
  if (state == null || state == AppLifecycleState.resumed) {
    return Future<void>.value();
  }
  final done = Completer<void>();
  late final AppLifecycleListener listener;
  late final Timer timer;
  void finish() {
    if (done.isCompleted) return;
    timer.cancel();
    listener.dispose();
    done.complete();
  }

  listener = AppLifecycleListener(onResume: finish);
  timer = Timer(timeout, finish);
  return done.future;
}

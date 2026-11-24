import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import 'screen_security_controller.dart';

/// What a screen with the recovery phrase does when the platform does not
/// confirm screen protection. Each route chooses (see `SecureScreen`).
enum ProtectionMode {
  /// For a screen that shows a phrase the app generated or keeps: it never
  /// opens without the protection, and says why, with a retry.
  blockOnFailure,

  /// For a screen where the user types or scans their own phrase: it opens
  /// under a warning that it may be captured, with a retry, so the user is
  /// never stuck there.
  warnOnFailure,
}

/// Builds [child], a screen with the recovery phrase, only once the platform
/// answered whether screenshots and screen recording are blocked.
///
/// It holds one claim on [ScreenSecurityController] while it is mounted: the
/// protection stays on under a screen pushed on top and while the app is in
/// the background, and goes when this screen leaves. Until the platform
/// answers, only the backdrop shows. If the platform refuses or does not
/// answer, [mode] decides: [ProtectionMode.blockOnFailure] never builds
/// [child] and says why, with a retry; [ProtectionMode.warnOnFailure]
/// builds it under a warning, with a retry.
class ProtectedContent extends StatefulWidget {
  const ProtectedContent({super.key, required this.mode, required this.child});

  final Widget child;

  final ProtectionMode mode;

  @override
  State<ProtectedContent> createState() => _ProtectedContentState();
}

enum _Protection { pending, confirmed, failed }

class _ProtectedContentState extends State<ProtectedContent> {
  final _security = ScreenSecurityController.instance;

  _Protection _protection = _Protection.pending;

  /// A retry from the warning waits for its answer. The screen under the
  /// warning stays built meanwhile, with what the user entered.
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    _claim();
  }

  /// Takes a claim and waits for its answer. A retry starts only after the
  /// previous claim failed, so one claim at most is waiting.
  Future<void> _claim() async {
    var protection = _Protection.failed;
    try {
      await _security.enable();
      // Android hands the window flag to the window manager on the next
      // traversal of the window, after the plugin answered. The content
      // waits one more frame, so that traversal has run first.
      await SchedulerBinding.instance.endOfFrame;
      protection = _Protection.confirmed;
    } on ScreenProtectionUnavailable {
      // The content stays unbuilt.
    }
    if (!mounted) return;
    setState(() {
      _protection = protection;
      _retrying = false;
    });
  }

  void _retry() {
    if (_retrying) return;
    // Gives back the claim that failed; the new claim asks the platform
    // again.
    _security.disable();
    setState(() {
      switch (widget.mode) {
        case ProtectionMode.blockOnFailure:
          _protection = _Protection.pending;
        case ProtectionMode.warnOnFailure:
          _retrying = true;
      }
    });
    _claim();
  }

  @override
  void dispose() {
    _security.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return switch ((_protection, widget.mode)) {
      (_Protection.pending, _) => const BackdropPageScaffold(
        title: '',
        body: Center(child: _DelayedSpinner()),
      ),
      (_Protection.confirmed, ProtectionMode.blockOnFailure) => widget.child,
      (_Protection.failed, ProtectionMode.blockOnFailure) => _ProtectionFailed(
        onRetry: _retry,
      ),
      (_, ProtectionMode.warnOnFailure) => _UnderCaptureWarning(
        warn: _protection == _Protection.failed,
        onRetry: _retrying ? null : _retry,
        child: widget.child,
      ),
    };
  }
}

/// [child] with, while [warn], a warning on top that the screen may be
/// captured and a retry of the protection.
///
/// [child] keeps its place in the tree with or without the warning, so it
/// keeps its state, such as the words typed, when the warning comes or goes.
class _UnderCaptureWarning extends StatelessWidget {
  const _UnderCaptureWarning({
    required this.warn,
    required this.onRetry,
    required this.child,
  });

  final bool warn;

  /// Null while a retry waits for its answer.
  final VoidCallback? onRetry;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (warn) _CaptureWarning(onRetry: onRetry),
        Expanded(
          // The warning takes the status bar.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: warn,
            child: child,
          ),
        ),
      ],
    );
  }
}

/// The warning that the screen may be captured, with a retry.
class _CaptureWarning extends StatelessWidget {
  const _CaptureWarning({required this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Material(
      color: context.colors.backgroundCard,
      shape: Border(bottom: BorderSide(color: AppSurfaces.hairline(context))),
      child: SafeArea(
        bottom: false,
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        Icons.no_photography_outlined,
                        size: 20,
                        color: context.appColors.warning,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(
                          t.screen_protection_warning,
                          style: context.textTheme.bodyMedium?.copyWith(
                            color: context.colors.textPrimary,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: onRetry,
                    child: Text(t.common_retry),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A spinner that shows only when the answer takes a moment, so a quick
/// answer does not flash it.
class _DelayedSpinner extends StatelessWidget {
  const _DelayedSpinner();

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 600),
      curve: const Interval(0.5, 1),
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: const CircularProgressIndicator(),
    );
  }
}

/// Why the screen stays closed, with a retry.
class _ProtectionFailed extends StatelessWidget {
  const _ProtectionFailed({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return BackdropPageScaffold(
      title: '',
      bottomAction: PrimaryButton(text: t.common_retry, onPressed: onRetry),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: BackdropPageScaffold.gutter,
            vertical: 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.no_photography_outlined,
                  size: 48,
                  color: context.colors.textSecondary,
                ),
              ),
              const SizedBox(height: 24),
              Semantics(
                header: true,
                child: Text(
                  t.screen_protection_failed_title,
                  textAlign: TextAlign.center,
                  style: context.textTheme.headlineSmall?.copyWith(
                    color: context.colors.textPrimary,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                t.screen_protection_failed_message,
                textAlign: TextAlign.center,
                style: context.textTheme.bodyLarge?.copyWith(
                  color: context.colors.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

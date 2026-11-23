import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import 'screen_security_controller.dart';

/// Builds [child], a screen with the recovery phrase, only once the platform
/// confirmed that screenshots and screen recording are blocked.
///
/// It holds one claim on [ScreenSecurityController] while it is mounted: the
/// protection stays on under a screen pushed on top and while the app is in
/// the background, and goes when this screen leaves. Until the platform
/// answers, only the backdrop shows. If the platform refuses or does not
/// answer, [child] is never built: the screen says why and offers a retry.
class ProtectedContent extends StatefulWidget {
  const ProtectedContent({super.key, required this.child});

  final Widget child;

  @override
  State<ProtectedContent> createState() => _ProtectedContentState();
}

enum _Protection { pending, confirmed, failed }

class _ProtectedContentState extends State<ProtectedContent> {
  final _security = ScreenSecurityController.instance;

  _Protection _protection = _Protection.pending;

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
    setState(() => _protection = protection);
  }

  void _retry() {
    // Gives back the claim that failed; the new claim asks the platform
    // again.
    _security.disable();
    setState(() => _protection = _Protection.pending);
    _claim();
  }

  @override
  void dispose() {
    _security.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return switch (_protection) {
      _Protection.confirmed => widget.child,
      _Protection.pending => const BackdropPageScaffold(
        title: '',
        body: Center(child: _DelayedSpinner()),
      ),
      _Protection.failed => _ProtectionFailed(onRetry: _retry),
    };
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

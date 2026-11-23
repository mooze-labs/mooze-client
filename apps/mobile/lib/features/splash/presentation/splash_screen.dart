import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/svg.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/features/merchant/presentation/providers/usecase_providers.dart';
import 'package:mooze_mobile/shared/utils/result.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import '../../../shared/key_management/providers/mnemonic_provider.dart';
import '../../../shared/key_management/providers/has_pin_provider.dart';
import '../../../shared/key_management/providers/key_store_provider.dart';
import '../../../shared/storage/mnemonic_prefetch.dart';
import '../../settings/presentation/actions/navigation_action.dart';
import '../../setup/presentation/providers/onboarding_provider.dart';
import '../../../routes.dart';
import 'widgets/splash_background.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with TickerProviderStateMixin {
  late AnimationController _logoController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _fadeAnimation;

  bool _showLoader = false;

  bool _navigationStarted = false;

  static const _animationDuration = Duration(milliseconds: 800);
  static const _delayBeforeLoader = Duration(milliseconds: 300);
  static const double _logoWidth = 256.0;
  static const double _logoHeight = 52.0;
  static const double _loaderSize = 25.0;
  static const double _spacingBetweenElements = 24.0;

  @override
  void initState() {
    super.initState();
    _initAnimations();
    _startAnimationSequence();
  }

  @override
  void dispose() {
    _logoController.dispose();
    super.dispose();
  }

  /// Initializes the animation controllers and tweens.
  void _initAnimations() {
    _logoController = AnimationController(
      vsync: this,
      duration: _animationDuration,
    );

    _scaleAnimation = Tween(begin: 0.8, end: 1.0).animate(
      CurvedAnimation(parent: _logoController, curve: Curves.easeOutBack),
    );

    _fadeAnimation = Tween(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _logoController, curve: Curves.easeIn));
  }

  /// Starts the logo animation, then triggers the loader display with a delay.
  void _startAnimationSequence() {
    _logoController.forward().whenComplete(() {
      Future.delayed(_delayBeforeLoader, () {
        if (mounted) {
          setState(() => _showLoader = true);
        }
      });
    });
  }

  /// Handles navigation based on mnemonic state
  void _handleNavigation(Option<String> mnemonic) async {
    if (kDebugMode) {
      debugPrint(
        "[SplashScreen] Handling navigation, isSome: ${mnemonic.isSome()}",
      );
    }

    // Check if onboarding has been completed
    final onboardingService = ref.read(onboardingServiceProvider);
    final hasCompletedOnboarding = await onboardingService
        .isOnboardingCompleted();

    // Check if was in merchant mode
    final checkMerchantModeUseCase = ref.read(checkMerchantModeUseCaseProvider);
    final merchantModeResult = await checkMerchantModeUseCase();

    bool wasInMerchantMode = false;
    if (merchantModeResult is Success<bool>) {
      wasInMerchantMode = merchantModeResult.data;
    }

    // When the app restarts while merchant mode was active, reset the origin
    // to '/home' so the exit screen always returns home, not to the previous
    // session's origin route.
    if (wasInMerchantMode) {
      final activateMerchantModeUseCase = ref.read(
        activateMerchantModeUseCaseProvider,
      );
      await activateMerchantModeUseCase(origin: '/home');
    }

    if (kDebugMode) {
      debugPrint("[SplashScreen] Was in merchant mode: $wasInMerchantMode");
    }

    // Use WidgetsBinding to ensure navigation happens after build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final auth = ref.read(appAuthStateProvider);
        mnemonic.fold(
          () {
            // The route guard opens the onboarding only without a wallet.
            auth.setNoWallet();
            unawaited(_settlePreviousInstall());
            // No mnemonic found: the onboarding shows until it is done, on
            // the first launch and again after the wallet is deleted.
            if (!hasCompletedOnboarding) {
              if (kDebugMode) {
                debugPrint(
                  "[SplashScreen] First time user, redirecting to /setup/onboarding",
                );
              }
              context.go('/setup/onboarding');
              return;
            }
            if (kDebugMode) {
              debugPrint(
                "[SplashScreen] No mnemonic found, redirecting to /setup/first-access",
              );
            }
            context.go('/setup/first-access');
          },
          (mnemonicValue) {
            // Mnemonic exists - user already has wallet, mark onboarding as completed
            if (kDebugMode) {
              debugPrint(
                "[SplashScreen] Mnemonic exists, checking PIN status...",
              );
            }
            // Mark onboarding as completed for existing users
            if (!hasCompletedOnboarding) {
              onboardingService.setOnboardingCompleted();
            }

            // If was in merchant mode, require PIN before returning to merchant mode
            // A wallet exists: nothing of it opens before the PIN. Merchant
            // mode keeps the kiosk open, and its exit asks for the PIN.
            auth.lock();
            // A wallet left by an earlier installation of the app opens
            // only by the user's choice.
            if (ref.read(previousInstallProvider).walletPending) {
              context.go('/setup/previous-wallet');
              return;
            }
            if (wasInMerchantMode) {
              if (kDebugMode) {
                debugPrint(
                  "[SplashScreen] Was in merchant mode, navigating to exit screen...",
                );
              }
              context.go('/merchant/exit');
            } else {
              _checkPinAndNavigate(mnemonicValue);
            }
          },
        );
      }
    });
  }

  /// No wallet is stored, so a later one is this installation's own. Only a
  /// read that found nothing settles it: after a failed read the question
  /// stays for the next launch.
  Future<void> _settlePreviousInstall() async {
    final previous = ref.read(previousInstallProvider);
    if (!previous.walletPending) return;
    final keys = ref.read(keyStoreProvider);
    final stored = await keys.getKey(MnemonicPrefetch.key).run();
    if (stored case Right(value: None())) await previous.resolve();
  }

  /// Checks if PIN exists and navigates accordingly
  void _checkPinAndNavigate(String mnemonic) async {
    if (kDebugMode) {
      debugPrint("[SplashScreen] Checking PIN status asynchronously...");
    }

    try {
      final hasPin = await ref.read(hasPinProvider.future);

      if (kDebugMode) {
        debugPrint("[SplashScreen] PIN check completed, hasPin: $hasPin");
      }

      if (!mounted) return;

      if (hasPin) {
        // Both mnemonic and PIN exist - normal flow: verify PIN
        if (kDebugMode) {
          debugPrint(
            "[SplashScreen] Both mnemonic and PIN exist, verifying PIN...",
          );
        }
        _authenticateAndNavigate(mnemonic);
      } else {
        // Mnemonic exists but PIN doesn't - incomplete setup
        if (kDebugMode) {
          debugPrint(
            "[SplashScreen] Mnemonic exists but PIN doesn't, redirecting to create PIN...",
          );
        }
        // A wallet without a PIN has nothing to protect it yet: its setup
        // goes on, so the route guard treats it as no wallet.
        ref.read(appAuthStateProvider).setNoWallet();
        context.go('/setup/pin/new');
      }
    } catch (error, stackTrace) {
      if (kDebugMode) debugPrint("[SplashScreen] Error checking PIN: $error");
      if (kDebugMode) debugPrint("[SplashScreen] Stack trace: $stackTrace");
      // On error, redirect to first-access for safety
      if (mounted) {
        ref.read(appAuthStateProvider).setNoWallet();
        context.go('/setup/first-access');
      }
    }
  }

  void _handleError(Object error, StackTrace stackTrace) {
    if (kDebugMode) {
      debugPrint("[SplashScreen] Error from mnemonicProvider: $error");
    }
    if (kDebugMode) debugPrint("[SplashScreen] Stack trace: $stackTrace");

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (kDebugMode) {
          debugPrint(
            "[SplashScreen] Redirecting to /setup/first-access due to error",
          );
        }
        ref.read(appAuthStateProvider).setNoWallet();
        context.go('/setup/first-access');
      }
    });
  }

  void _authenticateAndNavigate(String mnemonic) async {
    if (kDebugMode) {
      debugPrint(
        "[SplashScreen] Starting authentication with session manager...",
      );
    }

    // Navigate to PIN verification screen
    if (!mounted) return;

    final container = ProviderScope.containerOf(context);
    final auth = container.read(appAuthStateProvider);

    final verifyPinArgs = VerifyPinArgs(
      onPinConfirmed: () {
        if (kDebugMode) {
          debugPrint("[SplashScreen] PIN confirmed, navigating to /home...");
        }

        // Invalidate hasPinProvider using container to avoid disposed widget error
        container.invalidate(hasPinProvider);

        // Navigate immediately — auth session is established in the background
        // by AuthInitializerWidget (via authInitializerProvider) once HomeScreen renders.
        // The PIN screen already marked the process authenticated. A page the
        // route guard held back before the PIN opens now, else home.
        rootNavigatorKey.currentContext?.go(
          auth.takePendingLocation() ?? '/home',
        );
      },
      forceAuth: true,
      canGoBack: false,
    );

    context.go('/setup/pin/verify', extra: verifyPinArgs);
  }

  @override
  Widget build(BuildContext context) {
    // Watch the mnemonic provider and handle navigation
    if (_showLoader && !_navigationStarted) {
      final currentLocation = GoRouterState.of(context).uri.toString();
      if (currentLocation.startsWith('/setup/')) {
        return _buildScaffold();
      }

      final mnemonicAsync = ref.watch(mnemonicProvider);

      mnemonicAsync.when(
        data: (mnemonic) {
          if (_navigationStarted) return;
          _navigationStarted = true;
          _handleNavigation(mnemonic);
        },
        loading: () {},
        error: (error, stackTrace) {
          if (_navigationStarted) return;
          _navigationStarted = true;
          _handleError(error, stackTrace);
        },
      );
    }

    return _buildScaffold();
  }

  Widget _buildScaffold() {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const SplashBackground(),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildLogoAnimation(),
                SizedBox(height: _spacingBetweenElements),
                // _buildLoader(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogoAnimation() {
    return ScaleTransition(
      scale: _scaleAnimation,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: SvgPicture.asset(
          'assets/logos/logo_primary.svg',
          width: _logoWidth,
          height: _logoHeight,
          colorFilter: ColorFilter.mode(
            context.colors.logoColor,
            BlendMode.srcIn,
          ),
        ),
      ),
    );
  }

  /// The loader keeps its slot from the first frame, so the logo never
  /// moves when it shows. It only fades in, and the splash usually leaves
  /// before it is fully visible.
  Widget _buildLoader() {
    return SizedBox.square(
      dimension: _loaderSize,
      child: AnimatedOpacity(
        opacity: _showLoader ? 1 : 0,
        duration: Motion.of(context, Motion.durationSlow),
        curve: Motion.curveEnter,
        child: CircularProgressIndicator(
          strokeWidth: 3,
          color: context.colorScheme.primary,
        ),
      ),
    );
  }
}

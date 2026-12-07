import 'package:flutter/foundation.dart';

import '../domain/entities/chain.dart';

/// The build configuration: every value a build sets with `--dart-define`,
/// read here and nowhere else.
///
/// A define set to an empty text counts as not set. Outside release any
/// value goes, so a debug run can reach a local backend. A release build
/// whose [releaseProblems] is not empty refuses to start (`EnvGuard`, first
/// in `main`).
@immutable
class Env {
  const Env._({
    required this.release,
    required this.backendApiUrlOverride,
    required this.paymentLinkApiUrl,
    required this.sideswapUrl,
    required this.sideswapApiKey,
    required this.posthogToken,
    required this.posthogHost,
    required this.analyticsEnvironment,
    required this.updateDataHost,
    required this.ipAddressApiUrl,
    required this.networkDefines,
    required this.debugDefines,
  });

  /// The configuration that [defines] give, name to value as
  /// `--dart-define` sets them. [debugDefines] names the debug-only defines
  /// that are set.
  factory Env.fromDefines(
    Map<String, String> defines, {
    required bool release,
    List<String> debugDefines = const [],
  }) {
    String? read(String name) {
      final value = defines[name];
      return value == null || value.isEmpty ? null : value;
    }

    return Env._(
      release: release,
      backendApiUrlOverride: read(_backendApiUrl),
      paymentLinkApiUrl: read(_paymentLinkApiUrl) ?? defaultPaymentLinkApiUrl,
      sideswapUrl: read(_sideswapUrl),
      sideswapApiKey: read(_sideswapApiKey) ?? defaultSideswapApiKey,
      posthogToken: read(_posthogToken) ?? '',
      posthogHost: read(_posthogHost) ?? '',
      analyticsEnvironment:
          read(_analyticsEnvironment) ?? defaultAnalyticsEnvironment,
      updateDataHost: read(_updateDataUrl) ?? defaultUpdateDataHost,
      ipAddressApiUrl: read(_ipAddressApiUrl) ?? defaultIpAddressApiUrl,
      networkDefines: Map.unmodifiable({
        for (final name in _networkDefineNames)
          if (read(name) case final value?) name: value,
      }),
      debugDefines: List.unmodifiable(debugDefines),
    );
  }

  /// The configuration of this build.
  static final Env current = Env.fromDefines(
    _buildDefines,
    release: kReleaseMode,
    debugDefines: _buildDebugDefines,
  );

  static const _backendApiUrl = 'BACKEND_API_URL';
  static const _paymentLinkApiUrl = 'PAYMENT_LINK_API_URL';
  static const _sideswapUrl = 'SIDESWAP_URL';
  static const _sideswapApiKey = 'SIDESWAP_API_KEY';
  static const _posthogToken = 'POSTHOG_TOKEN';
  static const _posthogHost = 'POSTHOG_HOST';
  static const _analyticsEnvironment = 'ANALYTICS_ENVIRONMENT';
  static const _updateDataUrl = 'UPDATE_DATA_URL';
  static const _ipAddressApiUrl = 'IP_ADDRESS_API_URL';
  static const _moozeNetwork = 'MOOZE_NETWORK';

  /// The older name of [_moozeNetwork], still in the launch configurations.
  /// It never picks the network: the "Development" launch sets it to
  /// testnet and has always run on mainnet. A release build still refuses
  /// it when it names another network.
  static const _blockchainNetworkType = 'BLOCKCHAIN_NETWORK_TYPE';
  static const _networkDefineNames = [_moozeNetwork, _blockchainNetworkType];

  /// The network of this build, as a constant, so that the Liquid asset ids
  /// can follow it and stay constants (`liquid_asset_ids.dart`). It is
  /// [network] of [current], by the same rule: `MOOZE_NETWORK` names it
  /// exactly, outside release only.
  static const AppNetwork buildNetwork = kReleaseMode
      ? AppNetwork.mainnet
      : String.fromEnvironment(_moozeNetwork) == 'testnet'
      ? AppNetwork.testnet
      : String.fromEnvironment(_moozeNetwork) == 'regtest'
      ? AppNetwork.regtest
      : AppNetwork.mainnet;

  static const Map<String, String> _buildDefines = {
    _backendApiUrl: String.fromEnvironment(_backendApiUrl),
    _paymentLinkApiUrl: String.fromEnvironment(_paymentLinkApiUrl),
    _sideswapUrl: String.fromEnvironment(_sideswapUrl),
    _sideswapApiKey: String.fromEnvironment(_sideswapApiKey),
    _posthogToken: String.fromEnvironment(_posthogToken),
    _posthogHost: String.fromEnvironment(_posthogHost),
    _analyticsEnvironment: String.fromEnvironment(_analyticsEnvironment),
    _updateDataUrl: String.fromEnvironment(_updateDataUrl),
    _ipAddressApiUrl: String.fromEnvironment(_ipAddressApiUrl),
    _moozeNetwork: String.fromEnvironment(_moozeNetwork),
    _blockchainNetworkType: String.fromEnvironment(_blockchainNetworkType),
  };

  /// The debug-only defines this build sets. Their names are constants
  /// folded at compile time, so a build that sets none carries none of them.
  static const List<String> _buildDebugDefines = [
    if (bootTraceRequested) 'MOOZE_BOOT_TRACE',
    if (mockRequests) 'MOCK_REQUESTS',
    if (crossChainPreview) 'CROSS_CHAIN_PREVIEW',
  ];

  /// `MOOZE_BOOT_TRACE`: trace the boot (`BootTracer`, never in release).
  /// A constant, so that release builds drop the tracer.
  static const bool bootTraceRequested = bool.fromEnvironment(
    'MOOZE_BOOT_TRACE',
  );

  /// `MOCK_REQUESTS`: the phone verification answers with mocks.
  static const bool mockRequests = bool.fromEnvironment('MOCK_REQUESTS');

  /// `CROSS_CHAIN_PREVIEW`: the cross-chain screens run on fake data, on
  /// any network and without the backend (`crossChainPreviewOverrides`).
  static const bool crossChainPreview = bool.fromEnvironment(
    'CROSS_CHAIN_PREVIEW',
  );

  /// The Mooze backend. The core has the same default.
  static const defaultBackendApiUrl = 'https://api.mooze.app';

  /// The payment-link API. Its routes live on `pay.mooze.app`;
  /// `api.mooze.app` answers 404 to them.
  static const defaultPaymentLinkApiUrl = 'https://pay.mooze.app';

  /// The SideSwap API key of the app.
  static const defaultSideswapApiKey =
      '5c85504bf60e13e0d58614cb9ed86cb2c163cfa402fb3a9e63cf76c7a7af46a1';

  static const defaultAnalyticsEnvironment = 'development';

  /// The host of `/app_version.json`, which names the current version.
  static const defaultUpdateDataHost =
      'mooze-public.s3.us-east-1.amazonaws.com';

  static const defaultIpAddressApiUrl = 'https://api.ipify.org?format=json';

  /// The hosts that a release build may reach through each define: the
  /// hosts the release builds use today. The Electrum servers and the fee
  /// and price sources are not defines: the core, the node settings and the
  /// code own them.
  static const Map<String, Set<String>> releaseHosts = {
    _backendApiUrl: {'api.mooze.app'},
    _paymentLinkApiUrl: {'pay.mooze.app'},
    _sideswapUrl: {'api.sideswap.io'},
    _posthogHost: {'us.i.posthog.com'},
    _updateDataUrl: {'mooze-public.s3.us-east-1.amazonaws.com'},
    _ipAddressApiUrl: {'api.ipify.org'},
  };

  /// True in a release build.
  final bool release;

  /// `BACKEND_API_URL`, or null when the build keeps the default.
  final String? backendApiUrlOverride;

  /// `PAYMENT_LINK_API_URL`.
  final String paymentLinkApiUrl;

  /// `SIDESWAP_URL`, or null for the core's default endpoint.
  final String? sideswapUrl;

  /// `SIDESWAP_API_KEY`.
  final String sideswapApiKey;

  /// `POSTHOG_TOKEN`, empty when unset: analytics is then off.
  final String posthogToken;

  /// `POSTHOG_HOST`, empty when unset: analytics is then off.
  final String posthogHost;

  /// `ANALYTICS_ENVIRONMENT`.
  final String analyticsEnvironment;

  /// `UPDATE_DATA_URL`: a host name, not a URL.
  final String updateDataHost;

  /// `IP_ADDRESS_API_URL`, for the phone verification.
  final String ipAddressApiUrl;

  /// The network defines that are set, name to value.
  final Map<String, String> networkDefines;

  /// The debug-only defines that are set.
  final List<String> debugDefines;

  /// The Mooze backend of this build.
  String get backendApiUrl => backendApiUrlOverride ?? defaultBackendApiUrl;

  /// The network the app runs on. Outside release, `MOOZE_NETWORK` picks
  /// `testnet` or `regtest` for the test-network build (README, "Test
  /// network"). A release build runs on mainnet whatever the defines say,
  /// and refuses to start when one names another network. A name that is
  /// not a network leaves mainnet, and [networkProblem] tells it.
  AppNetwork get network {
    if (release) return AppNetwork.mainnet;
    final name = networkDefines[_moozeNetwork];
    return name == null
        ? AppNetwork.mainnet
        : AppNetwork.values.asNameMap()[name] ?? AppNetwork.mainnet;
  }

  /// Why `MOOZE_NETWORK` cannot be honoured outside release: it is not the
  /// exact name of a network. Null when it can, or is not set, and in
  /// release, where [releaseProblems] rules. A debug run that would
  /// otherwise fall back to mainnet does not start (`TestNetworkGuard`).
  String? get networkProblem {
    final name = networkDefines[_moozeNetwork];
    if (release ||
        name == null ||
        AppNetwork.values.asNameMap().containsKey(name)) {
      return null;
    }
    return '$_moozeNetwork: not a network; use mainnet, testnet or regtest';
  }

  /// Why a release build must not run with this configuration; empty when
  /// it may. Never quotes a key, and of a URL only its scheme and host.
  List<String> get releaseProblems => [
    ?_urlProblem(_backendApiUrl, backendApiUrl, 'https'),
    ?_urlProblem(_paymentLinkApiUrl, paymentLinkApiUrl, 'https'),
    if (sideswapUrl case final url?) ?_urlProblem(_sideswapUrl, url, 'wss'),
    if (posthogHost.isNotEmpty)
      ?_urlProblem(_posthogHost, posthogHost, 'https'),
    ?_hostProblem(_updateDataUrl, updateDataHost),
    ?_urlProblem(_ipAddressApiUrl, ipAddressApiUrl, 'https'),
    for (final MapEntry(:key, :value) in networkDefines.entries)
      if (value.toLowerCase() != AppNetwork.mainnet.name)
        '$key: not mainnet; the app runs on mainnet only',
    for (final name in debugDefines) '$name: for debug builds only',
  ];

  static String? _urlProblem(String name, String value, String scheme) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return '$name: not a valid $scheme URL';
    }
    if (uri.scheme != scheme) return '$name: uses ${uri.scheme}, not $scheme';
    if (!_allowed(name, uri.host)) {
      return '$name: host ${uri.host} is not allowed';
    }
    return null;
  }

  static String? _hostProblem(String name, String value) {
    if (_allowed(name, value.toLowerCase())) return null;
    return _hostName.hasMatch(value)
        ? '$name: host $value is not allowed'
        : '$name: not a host name';
  }

  static bool _allowed(String name, String host) =>
      releaseHosts[name]?.contains(host) ?? false;

  static final _hostName = RegExp(r'^[A-Za-z0-9.-]{1,253}$');
}

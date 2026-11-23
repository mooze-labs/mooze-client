/// Limits of the HTTP clients the app builds in Dart. Neither `http` nor
/// Dio sets any by default, so a stalled server would hold a screen
/// forever. The same values as the core's HTTP client.
library;

/// Longest wait for a connection. Nothing was sent before it ends.
const httpConnectTimeout = Duration(seconds: 10);

/// Longest wait for an answer. A call that legitimately takes longer sets
/// its own limit and says why.
const httpRequestTimeout = Duration(seconds: 30);

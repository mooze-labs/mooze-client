import Flutter
import MetricKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    PrivacyCover.shared.install()
    CrashReports.shared.install()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let bootTimeChannel = FlutterMethodChannel(
      name: "com.mooze.deviceinfo/boot_time",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )

    bootTimeChannel.setMethodCallHandler { [weak self]
      (call: FlutterMethodCall, result: @escaping FlutterResult) in
      if call.method == "getBootTime", let self = self {
        result(self.getBootTime())
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    PrivacyCover.shared.register(
      messenger: engineBridge.applicationRegistrar.messenger()
    )

    BackupExclusion.register(messenger: engineBridge.applicationRegistrar.messenger())

    KeepAwake.register(messenger: engineBridge.applicationRegistrar.messenger())

    CrashReports.shared.register(messenger: engineBridge.applicationRegistrar.messenger())

    BroadcastBackgroundTasks.shared.register(
      messenger: engineBridge.applicationRegistrar.messenger())

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaymentLinkBridge") {
      PaymentLinkBridge.shared.register(with: registrar)
    }
  }

  private func getBootTime() -> Int64 {
    // ProcessInfo.processInfo.systemUptime returns time since boot
    let uptime = ProcessInfo.processInfo.systemUptime
    let currentTime = Date().timeIntervalSince1970
    let bootTime = currentTime - uptime

    // Returns in milliseconds
    return Int64(bootTime * 1000)
  }
}

/// Keeps the screen on while Dart asks for it (`KeepAwake` on the Dart
/// side): a phone that locks itself suspends the app, and cuts the import of
/// a long history.
enum KeepAwake {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.mooze/keep_awake", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "set", let on = call.arguments as? Bool else {
        return result(FlutterMethodNotImplemented)
      }
      UIApplication.shared.isIdleTimerDisabled = on
      result(nil)
    }
  }
}

/// Keeps the paths that Dart names out of iCloud and computer backups
/// (`BackupExclusion` on the Dart side). iOS backs up Application Support
/// unless a path says otherwise, and the logs of the app must stay on this
/// device. The flag on a directory covers everything inside it.
enum BackupExclusion {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.mooze/backup_exclusion", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "exclude" else { return result(FlutterMethodNotImplemented) }
      guard let path = call.arguments as? String else {
        return result(
          FlutterError(code: "bad_arguments", message: "a path is required", details: nil))
      }
      var url = URL(fileURLWithPath: path)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        result(nil)
      } catch {
        result(
          FlutterError(
            code: "exclude_failed", message: error.localizedDescription, details: nil))
      }
    }
  }
}

/// Asks iOS for time to finish a broadcast the user confirmed, should the
/// app leave the foreground in the middle of it (`BroadcastBackgroundTask`
/// on the Dart side).
///
/// Dart begins a task before the core signs and ends it once the core
/// answered. When the time runs out first, iOS calls the expiration
/// handler, which must end the task at once or iOS kills the app: it ends
/// it here and tells Dart, whose own end then finds nothing to do.
///
/// Everything runs on the main thread: the channel handler and the
/// expiration handler both do.
final class BroadcastBackgroundTasks {
  static let shared = BroadcastBackgroundTasks()

  private var channel: FlutterMethodChannel?
  /// The tasks begun and not ended, by the id Dart holds.
  private var open: [Int: UIBackgroundTaskIdentifier] = [:]
  private var lastId = 0

  private init() {}

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.mooze/background_task", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "begin":
        result(self.begin(name: call.arguments as? String ?? "broadcast"))
      case "end":
        if let id = (call.arguments as? NSNumber)?.intValue {
          self.end(id)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// The id of the new task, or nil when iOS grants none: no time is left.
  private func begin(name: String) -> Int? {
    lastId += 1
    let id = lastId
    let task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      self?.expire(id)
    }
    guard task != .invalid else { return nil }
    open[id] = task
    return id
  }

  /// Ends the task once. An id already ended, by Dart or by its expiry,
  /// does nothing.
  private func end(_ id: Int) {
    guard let task = open.removeValue(forKey: id) else { return }
    UIApplication.shared.endBackgroundTask(task)
  }

  private func expire(_ id: Int) {
    guard open[id] != nil else { return }
    end(id)
    channel?.invokeMethod("expired", arguments: id)
  }
}

/// Hands Dart (`NativeCrashReports`) the crashes of earlier runs that Dart
/// could not see: a signal in native code, a kill by the watchdog. MetricKit
/// delivers them on a later launch, and they wait here, in memory, until
/// Dart takes them with `previousCrashes`.
///
/// Only the time and the exception codes go to Dart, which redacts them and
/// keeps them in its log. Nothing leaves the device.
final class CrashReports: NSObject, MXMetricManagerSubscriber {
  static let shared = CrashReports()

  /// Longest description handed to Dart.
  private static let maxDetail = 500

  private var pending: [[String: Any]] = []
  private var installed = false

  private override init() {}

  /// Subscribes to MetricKit, early in the launch so that a delivery at
  /// launch is not missed.
  func install() {
    guard !installed else { return }
    installed = true
    MXMetricManager.shared.add(self)
  }

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.mooze/crash_reports", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "previousCrashes", let self else {
        return result(FlutterMethodNotImplemented)
      }
      result(self.pending)
      self.pending.removeAll()
    }
  }

  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    let crashes = payloads.flatMap { payload in
      (payload.crashDiagnostics ?? []).map { crash -> [String: Any] in
        [
          "time": Int64(payload.timeStampEnd.timeIntervalSince1970 * 1000),
          "kind": "native_crash",
          "detail": CrashReports.describe(crash),
        ]
      }
    }
    guard !crashes.isEmpty else { return }
    // MetricKit may call from its own queue; Dart reads on the main thread.
    DispatchQueue.main.async { self.pending.append(contentsOf: crashes) }
  }

  private static func describe(_ crash: MXCrashDiagnostic) -> String {
    var parts: [String] = []
    if let type = crash.exceptionType { parts.append("exception type \(type)") }
    if let code = crash.exceptionCode { parts.append("code \(code)") }
    if let signal = crash.signal { parts.append("signal \(signal)") }
    if let reason = crash.terminationReason { parts.append(reason) }
    return String(parts.joined(separator: ", ").prefix(maxDetail))
  }
}

/// Forwards the payment links the app is opened with to Dart
/// (`PaymentLinkChannel`).
///
/// `FlutterDeepLinkingEnabled` is off, so Flutter no longer turns
/// `bitcoin:`, `liquidnetwork:` and `liquid:` links into router locations: a
/// link is data, never a route. With scenes, a link arrives in the
/// connection options of the scene on a cold start, and through
/// `scene(_:openURLContexts:)` while the app runs. This object receives both
/// as a scene delegate of a plugin, so the scene delegate of Flutter stays as
/// it is.
///
/// The launch link waits here until Dart asks for it with `getInitialLink`;
/// links that arrive after that go out as `onLink`. Only payment schemes
/// pass, up to `maxLength` characters, the cap Dart applies too.
final class PaymentLinkBridge: NSObject, FlutterSceneLifeCycleDelegate {
  static let shared = PaymentLinkBridge()

  private static let maxLength = 4096
  private static let schemes: Set<String> = ["bitcoin", "liquidnetwork", "liquid"]

  private var channel: FlutterMethodChannel?
  private var pending: String?
  private var dartListening = false

  private override init() {}

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.mooze/payment_links", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "getInitialLink":
        // Dart set its handler before asking, so from now on links can go
        // straight to it.
        self.dartListening = true
        result(self.pending)
        self.pending = nil
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    registrar.addSceneDelegate(self)
  }

  /// Cold start. Returns `false` so other plugins still see the connection.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    if let contexts = connectionOptions?.urlContexts {
      _ = receive(contexts)
    }
    return false
  }

  /// A link opened while the app runs.
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    receive(URLContexts)
  }

  private func receive(_ contexts: Set<UIOpenURLContext>) -> Bool {
    var handled = false
    for context in contexts where forward(context.url.absoluteString) {
      handled = true
    }
    return handled
  }

  private func forward(_ raw: String) -> Bool {
    guard raw.count <= Self.maxLength,
      let scheme = URL(string: raw)?.scheme?.lowercased(),
      Self.schemes.contains(scheme)
    else { return false }
    if dartListening, let channel {
      channel.invokeMethod("onLink", arguments: raw)
    } else {
      // Before Dart listens, the newest link wins: it is the one the user
      // just opened.
      pending = raw
    }
    return true
  }
}

/// Hides the app behind a cover as it leaves the foreground: a picture of
/// the privacy shield of Flutter, which the Dart side paints off the screen
/// ahead of time, on the color of the backdrop until the first picture.
///
/// The privacy shield of Flutter needs a new frame, and iOS does not wait
/// for it: it may take the snapshot of the app switcher, or stop drawing the
/// app as the screen turns off, before that frame is on screen. This cover
/// is a view of the window, so iOS draws it at once, inside the very
/// notification that the scene is leaving.
///
/// The Dart side (`NativePrivacyCoverBridge`) tells it whether to cover at
/// all, as the privacy shield of Flutter: only while the user protects the
/// app switcher or locks the app. It sets its look, keeps it down while one
/// of our own system prompts is up (Face ID, the alert of a clipboard
/// read), which deactivates the app without leaving it, and releases it
/// once Flutter has drawn the app back. Should that never come, the cover
/// leaves on its own after a moment.
///
/// It listens to the notifications of the scene rather than overriding the
/// scene delegate, so the lifecycle of Flutter stays as it is.
final class PrivacyCover {
  static let shared = PrivacyCover()

  /// Time after the app is back before the cover leaves by itself.
  private static let fallbackDelay: TimeInterval = 1.5

  /// Time of the fade of the cover as it leaves.
  private static let fadeDuration: TimeInterval = 0.2

  private var color: UIColor = .systemBackground
  private var image: UIImage?
  /// Counts the pictures sent, so a picture decoded late never replaces a
  /// newer one.
  private var imageRequests = 0
  private let decoder = DispatchQueue(
    label: "com.mooze.privacy_cover.decode", qos: .userInitiated)
  private var suppressed = false
  /// Whether it covers the app at all. Covered until Flutter tells
  /// otherwise: a trip out of the app before Flutter starts stays covered.
  private var enabled = true
  private var cover: UIView?
  private var picture: UIImageView?
  private var fallback: DispatchWorkItem?
  private var installed = false

  private init() {}

  /// Listens to the scene. Without a queue, each block runs at once, on
  /// the main thread that posts the notification.
  func install() {
    guard !installed else { return }
    installed = true
    let center = NotificationCenter.default
    center.addObserver(
      forName: UIScene.willDeactivateNotification, object: nil, queue: nil
    ) { [weak self] note in
      guard let self, self.enabled, !self.suppressed else { return }
      self.raise(over: note.object as? UIWindowScene)
    }
    // A real trip out of the app: covered even under a prompt of ours.
    center.addObserver(
      forName: UIScene.didEnterBackgroundNotification, object: nil, queue: nil
    ) { [weak self] note in
      guard let self, self.enabled else { return }
      self.raise(over: note.object as? UIWindowScene)
    }
    center.addObserver(
      forName: UIScene.didActivateNotification, object: nil, queue: nil
    ) { [weak self] _ in
      self?.releaseLater()
    }
  }

  /// Answers `NativePrivacyCoverBridge`.
  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.mooze/privacy_cover", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "setColor":
        if let argb = (call.arguments as? NSNumber)?.uint32Value {
          self.color = UIColor(argb: argb)
        }
        result(nil)
      case "setImage":
        if let args = call.arguments as? [String: Any],
          let png = (args["png"] as? FlutterStandardTypedData)?.data,
          let scale = (args["scale"] as? NSNumber)?.doubleValue
        {
          self.prepare(png: png, scale: CGFloat(scale))
        }
        result(nil)
      case "setSuppressed":
        self.suppressed = (call.arguments as? Bool) ?? false
        result(nil)
      case "setEnabled":
        self.enabled = (call.arguments as? Bool) ?? true
        if !self.enabled { self.release() }
        result(nil)
      case "release":
        self.release()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Decodes the picture ahead of time, away from the main thread.
  ///
  /// A PNG decodes the first time it shows: on the main thread, inside the
  /// very commit that puts the cover on screen. For the picture of a whole
  /// screen that takes tens of milliseconds, time in which iOS may already
  /// take the snapshot of the app switcher: the first cover after a new
  /// picture would come too late. The decoded picture shows at once.
  private func prepare(png: Data, scale: CGFloat) {
    imageRequests += 1
    let request = imageRequests
    decoder.async { [weak self] in
      let picture = UIImage(data: png, scale: scale)
      let decoded = picture?.preparingForDisplay() ?? picture
      DispatchQueue.main.async {
        guard let self, request == self.imageRequests, let decoded else { return }
        self.image = decoded
      }
    }
  }

  private func raise(over scene: UIWindowScene?) {
    fallback?.cancel()
    fallback = nil
    guard let scene,
      let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first
    else { return }
    let view = cover ?? UIView()
    view.layer.removeAllAnimations()
    view.alpha = 1
    view.backgroundColor = color
    view.frame = window.bounds
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    let shield = picture ?? UIImageView()
    shield.image = image
    shield.contentMode = .scaleAspectFill
    shield.frame = view.bounds
    shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(shield)
    picture = shield
    // On top of everything the window shows, again if it is already there.
    window.addSubview(view)
    cover = view
    // On screen now, inside the notification, rather than at the end of
    // this turn of the run loop, after whatever else handles it.
    CATransaction.flush()
  }

  private func release() {
    fallback?.cancel()
    fallback = nil
    // Only over an active app. A release that arrives after the app left
    // the foreground again, a message of Flutter sent before the scene
    // deactivated, would take down the cover of that new trip, in the app
    // switcher. The next activation releases it.
    let active = UIApplication.shared.connectedScenes.contains {
      $0.activationState == .foregroundActive
    }
    guard active, let view = cover else { return }
    cover = nil
    picture = nil
    UIView.animate(
      withDuration: Self.fadeDuration,
      animations: { view.alpha = 0 },
      completion: { _ in view.removeFromSuperview() })
  }

  private func releaseLater() {
    fallback?.cancel()
    let item = DispatchWorkItem { [weak self] in self?.release() }
    fallback = item
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.fallbackDelay, execute: item)
  }
}

extension UIColor {
  /// A color from 0xAARRGGBB, as Flutter writes it.
  fileprivate convenience init(argb: UInt32) {
    self.init(
      red: CGFloat((argb >> 16) & 0xFF) / 255,
      green: CGFloat((argb >> 8) & 0xFF) / 255,
      blue: CGFloat(argb & 0xFF) / 255,
      alpha: CGFloat((argb >> 24) & 0xFF) / 255)
  }
}

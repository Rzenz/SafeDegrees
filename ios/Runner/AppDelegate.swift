import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Set from Flutter (`Native.setCloseWarning`) while background alarms are on.
  private var warnOnClose = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets flutter_local_notifications show alerts and handle the Stop action.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SafeDegreesBackground")
    else { return }
    let channel = FlutterMethodChannel(
      name: "safedegrees/background", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setCloseWarning":
        let on = (call.arguments as? [String: Any])?["on"] as? Bool ?? false
        self?.warnOnClose = on
        if on {
          UNUserNotificationCenter.current().removeDeliveredNotifications(
            withIdentifiers: [AppDelegate.closedId])
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static let closedId = "closed"

  /// Swiped out of the app switcher: Flutter is about to stop, and the alarms
  /// with it. Leave a notification saying so.
  override func applicationWillTerminate(_ application: UIApplication) {
    if warnOnClose {
      let content = UNMutableNotificationContent()
      content.title = "Temperature alarms are off"
      content.body =
        "SafeDegrees was closed, so it can't ring when the water gets too hot or too cold. "
        + "Open it and leave it in the app switcher."
      content.sound = .default
      let request = UNNotificationRequest(
        identifier: AppDelegate.closedId, content: content,
        trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
      // The process ends right after this returns; wait (briefly) until the
      // notification is handed to the system.
      let done = DispatchSemaphore(value: 0)
      UNUserNotificationCenter.current().add(request) { _ in done.signal() }
      _ = done.wait(timeout: .now() + 1)
    }
    super.applicationWillTerminate(application)
  }
}

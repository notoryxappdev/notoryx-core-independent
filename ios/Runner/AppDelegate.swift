import Flutter
import UIKit
import UserNotifications
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Whether the app's plugins are there. They come with its window, which iOS can leave out when
  /// it starts the app only for a button on a notification.
  private var hasPlugins = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets message notifications show while the app is open.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // The buttons on a notification run in an engine of their own. It gets only this one plugin:
    // a second Bluetooth plugin there could take the radio's connection from the app.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      if let registrar = registry.registrar(forPlugin: "FlutterLocalNotificationsPlugin") {
        FlutterLocalNotificationsPlugin.register(with: registrar)
      }
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    hasPlugins = true
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      super.userNotificationCenter(
        center, didReceive: response, withCompletionHandler: completionHandler)
    } else if hasPlugins {
      // iOS can put the app to sleep as soon as it's told that a button has been dealt with, and
      // the plugin says so before the reply is with the radio.
      super.userNotificationCenter(center, didReceive: response) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: completionHandler)
      }
    } else if let reply = response as? UNTextInputNotificationResponse {
      showUnsent(reply, done: completionHandler)
    } else {
      completionHandler()
    }
  }

  /// Shows a typed reply again as not sent yet, like `notification_replies.dart` does when it can
  /// run. The answered notification brought along the words for it.
  private func showUnsent(_ reply: UNTextInputNotificationResponse, done: @escaping () -> Void) {
    let answered = reply.notification.request.content
    let text = reply.userText.trimmingCharacters(in: .whitespacesAndNewlines)
    let id = 0x1000_0000 | (Int(Date().timeIntervalSince1970 * 1000) & 0xfff_ffff)
    guard !text.isEmpty,
      let encoded = answered.userInfo["payload"] as? String,
      var payload = try? JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any],
      let title = payload["unsentTitle"] as? String,
      let hint = payload["unsentHint"] as? String
    else { return done() }
    payload["id"] = id
    payload["draft"] = text
    guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return done() }

    let content = UNMutableNotificationContent()
    content.title = title
    content.body = "\(text)\n\(hint)"
    content.sound = answered.sound
    content.userInfo = answered.userInfo
    content.userInfo["NotificationId"] = id
    content.userInfo["payload"] = String(decoding: data, as: UTF8.self)
    let request = UNNotificationRequest(identifier: "\(id)", content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { _ in
      DispatchQueue.main.async(execute: done)
    }
  }
}

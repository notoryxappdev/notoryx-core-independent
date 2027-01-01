import Flutter
import Network
import UIKit
import UserNotifications
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Whether the app's plugins are there. They come with its window, which iOS can leave out when
  /// it starts the app only for a button on a notification.
  private var hasPlugins = false

  private let wifiRadios = WifiRadioBrowser()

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
    let messenger = engineBridge.applicationRegistrar.messenger()
    DeepLinks.shared.register(with: messenger)
    wifiRadios.register(with: messenger)
    // The number of unread messages on the icon, for `icon_badge.dart`.
    FlutterMethodChannel(name: "notoryx/badge", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "set", let count = call.arguments as? Int else {
          return result(FlutterMethodNotImplemented)
        }
        if #available(iOS 16.0, *) {
          UNUserNotificationCenter.current().setBadgeCount(count)
        } else {
          UIApplication.shared.applicationIconBadgeNumber = count
        }
        result(nil)
      }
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

/// Finds radios on the Wi-Fi network for `wifi_radios.dart`. An iPhone lets an app ask the network
/// itself only with a special permission, but answers for the services listed in Info.plist.
///
/// Each event is everything found so far. Nothing connects to a radio to find out where it is.
final class WifiRadioBrowser: NSObject, FlutterStreamHandler, NetServiceDelegate {
  private static let service = "_meshcore._tcp"
  private static let most = 32

  private var browser: NWBrowser?
  private var sink: FlutterEventSink?
  private var texts: [String: [String: String]] = [:]
  private var services: [String: NetService] = [:]

  func register(with messenger: FlutterBinaryMessenger) {
    FlutterEventChannel(name: "notoryx/wifi_radios", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  func onListen(
    withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    stop()
    sink = events
    let browser = NWBrowser(
      for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: NWParameters())
    self.browser = browser
    browser.stateUpdateHandler = { [weak self] state in
      switch state {
      case .failed(let error), .waiting(let error):
        // Waiting is what it says when the person refused the local network.
        self?.sink?(
          FlutterError(code: "browse", message: error.localizedDescription, details: nil))
      default:
        break
      }
    }
    browser.browseResultsChangedHandler = { [weak self] results, _ in self?.found(results) }
    browser.start(queue: .main)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    return nil
  }

  private func stop() {
    browser?.stateUpdateHandler = nil
    browser?.browseResultsChangedHandler = nil
    browser?.cancel()
    browser = nil
    services.values.forEach {
      $0.delegate = nil
      $0.stop()
    }
    services = [:]
    texts = [:]
    sink = nil
  }

  private func found(_ results: Set<NWBrowser.Result>) {
    var present = Set<String>()
    for result in results.prefix(Self.most) {
      guard case .service(let name, let type, let domain, _) = result.endpoint else { continue }
      present.insert(name)
      if case .bonjour(let text) = result.metadata { texts[name] = text.dictionary }
      if services[name] == nil {
        let service = NetService(domain: domain, type: type, name: name)
        services[name] = service
        service.delegate = self
        service.resolve(withTimeout: 5)
      }
    }
    for name in services.keys where !present.contains(name) {
      services[name]?.delegate = nil
      services[name]?.stop()
      services[name] = nil
      texts[name] = nil
    }
    tell()
  }

  func netServiceDidResolveAddress(_ sender: NetService) { tell() }

  private func tell() {
    sink?(
      services.compactMap { name, service -> [String: Any]? in
        let addresses = (service.addresses ?? []).compactMap(Self.text)
        guard service.port > 0, !addresses.isEmpty else { return nil }
        return [
          "name": name, "port": service.port, "addresses": addresses, "txt": texts[name] ?? [:],
        ]
      })
  }

  /// An address as numbers, such as 192.168.4.1.
  private static func text(_ address: Data) -> String? {
    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    let result = address.withUnsafeBytes { raw -> Int32 in
      guard let sockaddr = raw.bindMemory(to: sockaddr.self).baseAddress else { return -1 }
      return getnameinfo(
        sockaddr, socklen_t(address.count), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
    }
    return result == 0 ? String(cString: host) : nil
  }
}

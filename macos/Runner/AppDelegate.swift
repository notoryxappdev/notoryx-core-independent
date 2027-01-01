import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    super.application(application, open: urls)
    urls.forEach { DeepLinks.shared.opened($0) }
  }
}

/// Sends `meshcore://` links from other apps to `deep_link_handler.dart`. One that comes before
/// the app's pages are there waits for them.
final class DeepLinks: NSObject, FlutterStreamHandler {
  static let shared = DeepLinks()

  private var sink: FlutterEventSink?
  private var waiting: String?

  func register(with messenger: FlutterBinaryMessenger) {
    FlutterEventChannel(name: "notoryx/deeplink", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  func opened(_ url: URL) {
    guard url.scheme?.lowercased() == "meshcore" else { return }
    if let sink = sink {
      sink(url.absoluteString)
    } else {
      waiting = url.absoluteString
    }
  }

  func onListen(
    withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    sink = events
    if let link = waiting {
      waiting = nil
      events(link)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

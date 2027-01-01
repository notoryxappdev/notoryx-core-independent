import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    // The link the app was opened with.
    connectionOptions.urlContexts.forEach { DeepLinks.shared.opened($0.url) }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    URLContexts.forEach { DeepLinks.shared.opened($0.url) }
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

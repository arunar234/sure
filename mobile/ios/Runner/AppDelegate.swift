import AuthenticationServices
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AmazonSyncPlugin") {
      AmazonSyncPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WebAuthPlugin") {
      WebAuthPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DevicePlugin") {
      DevicePlugin.register(with: registrar)
    }
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    DevicePlugin.shared?.registered(deviceToken)
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    DevicePlugin.shared?.registrationFailed(error)
  }
}

/// Opens a page in a secure in-app browser (ASWebAuthenticationSession) that
/// closes itself when the page navigates to `callbackScheme://…`. Used for
/// Plaid Link: Flutter calls `start` with `{url, callbackScheme}` and gets the
/// callback URL back, or `null` if the person closed the sheet. With
/// `ephemeral`, the sheet keeps no cookies from Safari or earlier runs.
final class WebAuthPlugin: NSObject, ASWebAuthenticationPresentationContextProviding {
  private var session: ASWebAuthenticationSession?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "auditor/web_auth", binaryMessenger: registrar.messenger())
    let plugin = WebAuthPlugin()
    channel.setMethodCallHandler(plugin.handle)
    objc_setAssociatedObject(registrar, &WebAuthPlugin.key, plugin, .OBJC_ASSOCIATION_RETAIN)
  }
  private static var key = 0

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "start",
          let args = call.arguments as? [String: Any],
          let urlString = args["url"] as? String, let url = URL(string: urlString),
          let scheme = args["callbackScheme"] as? String else {
      return result(FlutterMethodNotImplemented)
    }
    let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { [weak self] callback, error in
      self?.session = nil
      if let callback {
        result(callback.absoluteString)
      } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
        result(nil)
      } else {
        result(FlutterError(code: "web_auth_failed", message: error?.localizedDescription, details: nil))
      }
    }
    session.presentationContextProvider = self
    // A new bank starts from a clean browser, so Plaid and the last bank's
    // sign-in aren't remembered; fixing a connection may reuse Safari's.
    session.prefersEphemeralWebBrowserSession = (args["ephemeral"] as? Bool) ?? false
    self.session = session
    if !session.start() {
      self.session = nil
      result(FlutterError(code: "web_auth_failed", message: "Couldn't open the sign-in sheet", details: nil))
    }
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
  }
}

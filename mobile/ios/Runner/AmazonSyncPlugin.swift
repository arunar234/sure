import Flutter
import SwiftUI
import UIKit

/// Bridges Flutter's Amazon screen to the native Amazon browser.
///
/// Flutter → iOS: `open` presents the browser and completes when it is closed.
/// iOS → Flutter: `authHeaders` returns `{baseUrl, headers}` so every upload uses
/// a fresh token from the app's AuthProvider (it refreshes expired tokens).
final class AmazonSyncPlugin: NSObject {
    private let channel: FlutterMethodChannel

    static func register(with registrar: FlutterPluginRegistrar) {
        let plugin = AmazonSyncPlugin(channel: FlutterMethodChannel(name: "auditor/amazon_sync", binaryMessenger: registrar.messenger()))
        plugin.channel.setMethodCallHandler(plugin.handle)
        objc_setAssociatedObject(registrar, &AmazonSyncPlugin.key, plugin, .OBJC_ASSOCIATION_RETAIN)
    }
    private static var key = 0

    private init(channel: FlutterMethodChannel) { self.channel = channel }

    /// Flutter delivers platform-channel calls on the main thread.
    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        MainActor.assumeIsolated { open(call, result: result) }
    }

    @MainActor
    private func open(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == "open" else { return result(FlutterMethodNotImplemented) }
        guard let top = Self.topViewController() else {
            return result(FlutterError(code: "no_window", message: "No window to present from", details: nil))
        }
        var host: UIViewController?
        let browser = AmazonBrowser(server: AuditorServer(channel: channel)) {
            host?.dismiss(animated: true) { result(nil) }
        }
        let controller = UIHostingController(rootView: browser)
        controller.modalPresentationStyle = .fullScreen
        host = controller
        top.present(controller, animated: true)
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

/// Uploads captured Amazon pages to the Auditor server's API.
@MainActor
final class AuditorServer {
    private let channel: FlutterMethodChannel

    init(channel: FlutterMethodChannel) { self.channel = channel }

    func postCapture(account: String, url: String, html: String) async throws -> [String: Any] {
        let (baseUrl, headers) = try await auth()
        guard let endpoint = URL(string: baseUrl + "/api/v1/amazon/captures") else { return ["error": "Bad server URL"] }
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["account": account, "url": url, "html": html])

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            return ["error": status == 401 ? "Signed out of Auditor. Sign in again in the app." : "Server said \(status)"]
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? ["error": "No reply from Auditor"]
    }

    func postSession(account: String, cookies: [[String: String]], userAgent: String) async throws {
        let (baseUrl, headers) = try await auth()
        guard let endpoint = URL(string: baseUrl + "/api/v1/amazon/session") else { throw URLError(.badURL) }
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["account": account, "cookies": cookies, "user_agent": userAgent])

        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "Auditor", code: status, userInfo: [NSLocalizedDescriptionKey: "Server said \(status)"])
        }
    }

    private func auth() async throws -> (String, [String: String]) {
        try await withCheckedThrowingContinuation { cont in
            channel.invokeMethod("authHeaders", arguments: nil) { reply in
                if let map = reply as? [String: Any], let base = map["baseUrl"] as? String,
                   let headers = map["headers"] as? [String: String] {
                    cont.resume(returning: (base, headers))
                } else {
                    let message = (reply as? FlutterError)?.message ?? "Sign in to Auditor first."
                    cont.resume(throwing: NSError(domain: "Auditor", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
                }
            }
        }
    }
}

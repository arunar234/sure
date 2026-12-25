import Flutter
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// What Flutter needs from the phone, over the "auditor/device" channel:
///
///   pickFile  {source: camera | photos | files}  → a file path, or nil if cancelled
///   share     {path}                             → opens the share sheet
///   enablePush                                   → {token, environment}, or an error
///   setBadge  {count}
///   saveWidget {json}                            → what the Home Screen widget shows
///
/// iOS → Flutter: `openAlert` with a tapped notification's data.
final class DevicePlugin: NSObject {
  static let appGroup = "group.com.arun.auditor.mobile"
  private(set) static var shared: DevicePlugin?

  private let channel: FlutterMethodChannel
  private var pick: FlutterResult?
  private var push: FlutterResult?
  /// A notification that opened the app before Flutter was listening.
  private var launchAlert: [String: Any]?

  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = DevicePlugin(channel: FlutterMethodChannel(name: "auditor/device", binaryMessenger: registrar.messenger()))
    plugin.channel.setMethodCallHandler { [weak plugin] call, result in
      MainActor.assumeIsolated { plugin?.handle(call, result: result) }
    }
    shared = plugin
    UNUserNotificationCenter.current().delegate = plugin
  }

  private init(channel: FlutterMethodChannel) { self.channel = channel }

  @MainActor
  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "pickFile": pickFile(args["source"] as? String ?? "photos", result: result)
    case "share": share(args["path"] as? String ?? "", result: result)
    case "enablePush": enablePush(result)
    case "launchAlert":
      result(launchAlert)
      launchAlert = nil
    case "setBadge":
      UNUserNotificationCenter.current().setBadgeCount(args["count"] as? Int ?? 0)
      result(nil)
    case "saveWidget":
      // Nil until the app is signed with the App Group; the widget needs it too.
      let store = UserDefaults(suiteName: Self.appGroup)
      store?.set(args["json"] as? String, forKey: "snapshot")
      HomeScreenWidget.reload()
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Files

  @MainActor
  private func pickFile(_ source: String, result: @escaping FlutterResult) {
    guard pick == nil, let top = Self.top() else { return result(nil) }
    let picker: UIViewController
    switch source {
    case "camera":
      guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
        return result(FlutterError(code: "no_camera", message: "This device has no camera.", details: nil))
      }
      let camera = UIImagePickerController()
      camera.sourceType = .camera
      camera.delegate = self
      picker = camera
    case "files":
      let files = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .image], asCopy: true)
      files.delegate = self
      picker = files
    default:
      var config = PHPickerConfiguration()
      config.filter = .images
      let photos = PHPickerViewController(configuration: config)
      photos.delegate = self
      picker = photos
    }
    pick = result
    // Swiping the sheet away must still answer Flutter.
    picker.presentationController?.delegate = self
    top.present(picker, animated: true)
  }

  private func finishPick(_ value: Any?) {
    pick?(value)
    pick = nil
  }

  /// A receipt stays readable at 2400px, and a photo that size uploads quickly.
  private func save(_ image: UIImage) -> String? {
    let longest = max(image.size.width, image.size.height) * image.scale
    let ratio = min(1, 2400 / longest)
    let size = CGSize(width: image.size.width * image.scale * ratio, height: image.size.height * image.scale * ratio)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("receipt-\(UUID().uuidString.prefix(8)).jpg")
    return (try? data.write(to: url, options: .completeFileProtection)) == nil ? nil : url.path
  }

  @MainActor
  private func share(_ path: String, result: @escaping FlutterResult) {
    guard FileManager.default.fileExists(atPath: path), let top = Self.top() else { return result(false) }
    let sheet = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
    // iPad shows it as a popover and needs somewhere to point.
    sheet.popoverPresentationController?.sourceView = top.view
    sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
    sheet.popoverPresentationController?.permittedArrowDirections = []
    sheet.completionWithItemsHandler = { _, _, _, _ in result(true) }
    top.present(sheet, animated: true)
  }

  // MARK: Notifications

  @MainActor
  private func enablePush(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
      DispatchQueue.main.async {
        guard granted else {
          return result(FlutterError(code: "denied", message: "Notifications are off for Auditor. Turn them on in Settings › Notifications.", details: nil))
        }
        self.push?(nil)
        self.push = result
        UIApplication.shared.registerForRemoteNotifications()
      }
    }
  }

  func registered(_ token: Data) {
    push?(["token": token.map { String(format: "%02x", $0) }.joined(), "environment": Self.pushEnvironment])
    push = nil
  }

  func registrationFailed(_ error: Error) {
    push?(FlutterError(code: "unavailable", message: "This copy of Auditor isn't set up for notifications yet.", details: error.localizedDescription))
    push = nil
  }

  /// Builds installed from Xcode carry their profile and use Apple's test
  /// push service; TestFlight and App Store builds don't, and use the live one.
  private static var pushEnvironment: String {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .isoLatin1),
          let key = text.range(of: "<key>aps-environment</key>") else { return "production" }
    return text[key.upperBound...].prefix(60).contains("development") ? "sandbox" : "production"
  }

  @MainActor
  static func top() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    var top = scenes.flatMap(\.windows).first { $0.isKeyWindow }?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }
}

extension DevicePlugin: UNUserNotificationCenterDelegate {
  // Shown even while the app is open.
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound, .badge]
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    let info = response.notification.request.content.userInfo
    let data = Dictionary(uniqueKeysWithValues: info.compactMap { key, value in (key as? String).flatMap { name in (value as? String).map { (name, $0) } } })
    await MainActor.run {
      launchAlert = data
      channel.invokeMethod("openAlert", arguments: data) { [weak self] reply in
        // Flutter took it, so it isn't also a launch notification.
        if (reply as? Bool) == true { self?.launchAlert = nil }
      }
    }
  }
}

extension DevicePlugin: UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
    picker.dismiss(animated: true)
    finishPick((info[.originalImage] as? UIImage).flatMap(save))
  }

  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    picker.dismiss(animated: true)
    finishPick(nil)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return finishPick(nil) }
    provider.loadObject(ofClass: UIImage.self) { object, _ in
      let path = (object as? UIImage).flatMap(self.save)
      DispatchQueue.main.async { self.finishPick(path) }
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finishPick(urls.first?.path) }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finishPick(nil) }
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finishPick(nil) }
}

import WidgetKit

/// On its own because importing WidgetKit next to PhotosUI hides the photo
/// picker's types from Swift (Xcode 27.2).
enum HomeScreenWidget {
  static func reload() {
    WidgetCenter.shared.reloadAllTimelines()
  }
}

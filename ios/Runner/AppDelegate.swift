import Flutter
import UIKit
import UserNotifications
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    excludeLibraryFromDeviceBackup()
    // Loan reminders: without this the notifications plugin never hears about
    // a reminder arriving while the app is open, or about a tap on one.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerWidgetChannel(engineBridge.pluginRegistry)
  }

  /// Keeps the library (the database, covers and backups in Documents, and
  /// problem reports in Application Support) out of iCloud and computer
  /// backups of the device, matching Android's allowBackup="false". The
  /// reader keeps copies with Settings > Save a copy to… instead.
  /// Marking a folder excludes everything inside it, now and later.
  private func excludeLibraryFromDeviceBackup() {
    let fm = FileManager.default
    let dirs: [FileManager.SearchPathDirectory] = [.documentDirectory, .applicationSupportDirectory]
    for dir in dirs {
      guard var url = fm.urls(for: dir, in: .userDomainMask).first else { continue }
      try? fm.createDirectory(at: url, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? url.setResourceValues(values)
    }
  }

  /// The app pushes what the home-screen widget shows (the same channel and
  /// payload as Android's ReadingWidgetProvider); nothing else reads it. The
  /// text goes to the shared App Group, which only this app and its widget
  /// can open, and the widget is asked to redraw.
  private func registerWidgetChannel(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "KitabkhanaWidget") else { return }
    let channel = FlutterMethodChannel(
      name: "kitabkhana/widget", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "update" else { return result(FlutterMethodNotImplemented) }
      let data = call.arguments as? [String: Any] ?? [:]
      guard let defaults = UserDefaults(suiteName: "group.com.kitabkhana.kitabkhana") else {
        return result(false)
      }
      for key in ["label", "title", "subtitle", "footer"] {
        defaults.set(data[key] as? String ?? "", forKey: key)
      }
      defaults.set((data["progress"] as? NSNumber)?.intValue ?? -1, forKey: "progress")
      if #available(iOS 14.0, *) { WidgetCenter.shared.reloadAllTimelines() }
      result(true)
    }
  }
}

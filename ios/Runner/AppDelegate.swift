import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "com.mahmoudSafa.muslim/native_location",
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { call, result in
        guard call.method == "getTimeZoneInfo" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let now = Date()
        // This auto-updating proxy reflects system timezone changes while the
        // app is suspended when queried again on the next foreground resume.
        let zone = TimeZone.autoupdatingCurrent
        result([
          "identifier": zone.identifier,
          "offsetSeconds": zone.secondsFromGMT(for: now),
        ])
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

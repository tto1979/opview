import Flutter
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    // wake lock: toggle idle timer via platform channel
    let controller = window?.rootViewController as! FlutterViewController
    let channel = FlutterMethodChannel(
      name: "com.ct921.topview/wake_lock",
      binaryMessenger: controller.binaryMessenger)
    channel.setMethodCallHandler { (call, result) in
      if call.method == "setKeepScreenOn" {
        let enabled = (call.arguments as? Bool) ?? true
        UIApplication.shared.isIdleTimerDisabled = enabled
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // TOP: a page in the phone's browser (lib/top/services/links.dart)
    let links = FlutterMethodChannel(
      name: "com.ct921.topview/link",
      binaryMessenger: controller.binaryMessenger)
    links.setMethodCallHandler { (call, result) in
      if call.method == "open" {
        guard let link = call.arguments as? String, let url = URL(string: link) else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // TOP: the pairing codes and the devices' keys (lib/top/services/secrets.dart): in the keychain for this phone alone, which isn't in
    // the backups as the app's settings are
    let secrets = FlutterMethodChannel(
      name: "com.ct921.topview/secrets",
      binaryMessenger: controller.binaryMessenger)
    secrets.setMethodCallHandler { (call, result) in
      guard let arguments = call.arguments as? [String: Any], let key = arguments["key"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      var item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.ct921.topview",
      ]
      if call.method == "clear" {
        let status = SecItemDelete(item as CFDictionary) // all of them
        result(status == errSecSuccess || status == errSecItemNotFound)
        return
      }
      item[kSecAttrAccount as String] = key
      switch call.method {
      case "read":
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data {
          result(String(data: data, encoding: .utf8))
        } else if status == errSecItemNotFound {
          result(nil)
        } else {
          result(FlutterError(code: "\(status)", message: nil, details: nil))
        }
      case "write":
        var status: OSStatus
        if let value = arguments["value"] as? String {
          // over the one before it: that's not gone before the new one is there
          let new: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
          ]
          status = SecItemUpdate(item as CFDictionary, new as CFDictionary)
          if status == errSecItemNotFound {
            item.merge(new) { _, value in value }
            status = SecItemAdd(item as CFDictionary, nil)
          }
        } else {
          status = SecItemDelete(item as CFDictionary)
          if status == errSecItemNotFound { status = errSecSuccess }
        }
        if status == errSecSuccess {
          result(true)
        } else {
          result(FlutterError(code: "\(status)", message: nil, details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // start with screen on (matches Android FLAG_KEEP_SCREEN_ON in onCreate)
    UIApplication.shared.isIdleTimerDisabled = true

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

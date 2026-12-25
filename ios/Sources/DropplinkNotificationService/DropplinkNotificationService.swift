import Foundation
#if canImport(UserNotifications)
import UserNotifications

/// The Notification Service Extension for Dropplink pushes (docs/sdk-spec.md §11, Push receipts): records that
/// the push reached the phone, for the message's report, and attaches its image. Make it your extension's
/// principal class, or subclass it, and set `DropplinkAppGroup` in the extension's Info.plist to an App Group
/// the app shares (the same one as `DropplinkConfig.appGroup`).
///
/// Every Dropplink push sets `mutable-content`, so iOS runs the extension; other pushes pass through unchanged.
open class DropplinkNotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?

    open override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        self.contentHandler = contentHandler
        self.content = content
        let appGroup = Bundle.main.object(forInfoDictionaryKey: "DropplinkAppGroup") as? String
        DropplinkDelivery.record(userInfo: content.userInfo, appGroup: appGroup)
        DropplinkDelivery.attachImage(to: content) { [weak self] in self?.finish() }
    }

    open override func serviceExtensionTimeWillExpire() {
        finish()
    }

    private func finish() {
        guard let handler = contentHandler, let content else { return }
        contentHandler = nil
        handler(content)
    }
}

/// The pieces of `DropplinkNotificationService`, for an extension that has its own principal class.
public enum DropplinkDelivery {
    static let deliveredKey = "dropplink.delivered"
    static let maxKept = 200

    /// Records a Dropplink push as delivered in the App Group; the app sends it as `dropplink_push_delivered`.
    public static func record(userInfo: [AnyHashable: Any], appGroup: String?) {
        guard let appGroup, let id = userInfo["dropplink_mid"] as? String, !id.isEmpty, id.count <= 64,
              let defaults = UserDefaults(suiteName: appGroup)
        else { return }
        var ids = defaults.stringArray(forKey: deliveredKey) ?? []
        guard !ids.contains(id) else { return }
        ids.append(id)
        defaults.set(Array(ids.suffix(maxKept)), forKey: deliveredKey)
    }

    /// Downloads `dropplink_image` (https, up to 10 MB) as the notification's attachment, then calls `done`.
    public static func attachImage(to content: UNMutableNotificationContent, done: @escaping () -> Void) {
        guard let text = content.userInfo["dropplink_image"] as? String, let url = URL(string: text), url.scheme == "https" else {
            done()
            return
        }
        let task = URLSession.shared.downloadTask(with: url) { location, response, _ in
            defer { done() }
            guard let location, let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.expectedContentLength <= 10_000_000 else { return }
            let ext: String
            switch http.mimeType {
            case "image/png": ext = "png"
            case "image/gif": ext = "gif"
            default: ext = "jpg"
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            guard (try? FileManager.default.moveItem(at: location, to: file)) != nil,
                  let attachment = try? UNNotificationAttachment(identifier: "dropplink_image", url: file)
            else { return }
            content.attachments = [attachment]
        }
        task.resume()
    }
}
#endif

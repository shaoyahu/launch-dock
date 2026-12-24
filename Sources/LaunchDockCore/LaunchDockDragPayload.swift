import Foundation
import UniformTypeIdentifiers

/// Drag payload shared by LaunchDock's drag sources and drop targets.
///
/// The type is exported by LaunchDock and conforms to `public.item` so SwiftUI/AppKit
/// register it for drag and drop, but it is an app-private identifier that no other app
/// (including Finder) treats as text, a document or a file promise.
public enum LaunchDockDragPayload {
    public static let typeIdentifier = "com.launchdock.drag-item"
    public static let contentType = UTType(exportedAs: typeIdentifier, conformingTo: .item)

    public static func provider(for payload: String) -> NSItemProvider {
        NSItemProvider(item: payload as NSString, typeIdentifier: contentType.identifier)
    }

    public static func load(from providers: [NSItemProvider], completion: @escaping (String) -> Void) {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(typeIdentifier) }) else { return }
        load(from: provider, completion: completion)
    }

    public static func load(from provider: NSItemProvider, completion: @escaping (String) -> Void) {
        provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
            let payload: String?
            if let string = item as? String {
                payload = string
            } else if let string = item as? NSString {
                payload = string as String
            } else if let data = item as? Data {
                payload = String(data: data, encoding: .utf8)
            } else {
                payload = nil
            }
            guard let payload else { return }
            DispatchQueue.main.async { completion(payload) }
        }
    }
}

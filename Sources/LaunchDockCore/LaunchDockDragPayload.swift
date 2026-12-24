import Foundation
import UniformTypeIdentifiers

/// Drag payload shared by LaunchDock's drag sources and drop targets.
///
/// The type is exported by LaunchDock under an app-private identifier that no other app
/// (including Finder) treats as text, a document or a file promise. It conforms to
/// `public.data` and vends the payload as raw UTF-8 bytes: an `NSString` item under a
/// custom UTI reaches real drag destinations as a keyed-archive plist, which every drop
/// target reading the provider (shelf, top pins, dock strip, folder overlay) cannot decode.
public enum LaunchDockDragPayload {
    public static let typeIdentifier = "com.launchdock.drag-item"
    public static let contentType = UTType(exportedAs: typeIdentifier, conformingTo: .data)

    public static func provider(for payload: String) -> NSItemProvider {
        let data = Data(payload.utf8)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: typeIdentifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    public static func load(from providers: [NSItemProvider], completion: @escaping (String) -> Void) {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(typeIdentifier) }) else { return }
        load(from: provider, completion: completion)
    }

    public static func load(from provider: NSItemProvider, completion: @escaping (String) -> Void) {
        provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
            guard let data, let payload = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { completion(payload) }
        }
    }
}

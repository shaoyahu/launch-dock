import Foundation

/// A custom icon chosen for a folder. A `nil` icon on `AppFolder` keeps the automatic preview
/// built from the folder's first apps.
public struct FolderIcon: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case symbol
        case emoji
    }

    public var kind: Kind
    /// SF Symbol name for `.symbol`, or a single emoji character for `.emoji`.
    public var value: String
    /// Color token from `FolderIconCatalog.colors` for `.symbol`; empty for `.emoji`.
    public var color: String

    public init(kind: Kind, value: String, color: String = "") {
        self.kind = kind
        self.value = value
        self.color = color
    }

    public static func symbol(_ name: String, color: String = FolderIconCatalog.defaultColorID) -> FolderIcon {
        FolderIcon(kind: .symbol, value: name, color: color)
    }

    public static func emoji(_ emoji: String) -> FolderIcon {
        FolderIcon(kind: .emoji, value: emoji, color: "")
    }

    /// Cleans stored values so the UI only renders icons that exist in the catalog.
    /// Returns nil when the icon cannot be rendered (unknown symbol, empty emoji, ...).
    public func sanitized() -> FolderIcon? {
        switch kind {
        case .symbol:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard FolderIconCatalog.symbols.contains(trimmed) else { return nil }
            let token = color.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved = FolderIconCatalog.colors.contains { $0.id == token }
                ? token
                : FolderIconCatalog.defaultColorID
            return .symbol(trimmed, color: resolved)
        case .emoji:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = trimmed.first, !first.isWhitespace else { return nil }
            return .emoji(String(first))
        }
    }
}

public struct FolderIconColor: Equatable, Sendable {
    public let id: String
    public let hex: UInt32
    public let nameKey: L10nKey

    public init(id: String, hex: UInt32, nameKey: L10nKey) {
        self.id = id
        self.hex = hex
        self.nameKey = nameKey
    }
}

/// Built-in choices offered by the folder icon picker. Kept in Core so the stored tokens and
/// the picker stay in sync and can be covered by tests.
public enum FolderIconCatalog {
    public static let defaultColorID = "blue"

    public static let colors: [FolderIconColor] = [
        FolderIconColor(id: "red", hex: 0xD93E3E, nameKey: .colorRed),
        FolderIconColor(id: "orange", hex: 0xD9650F, nameKey: .colorOrange),
        FolderIconColor(id: "yellow", hex: 0xB8860B, nameKey: .colorYellow),
        FolderIconColor(id: "green", hex: 0x22985A, nameKey: .colorGreen),
        FolderIconColor(id: "teal", hex: 0x0E8F9C, nameKey: .colorTeal),
        FolderIconColor(id: "blue", hex: 0x0A6FE0, nameKey: .colorBlue),
        FolderIconColor(id: "indigo", hex: 0x4F4BD6, nameKey: .colorIndigo),
        FolderIconColor(id: "purple", hex: 0x8B45D4, nameKey: .colorPurple),
        FolderIconColor(id: "pink", hex: 0xD1306C, nameKey: .colorPink),
        FolderIconColor(id: "gray", hex: 0x7C838F, nameKey: .colorGray)
    ]

    /// Curated SF Symbols; the app filters out any name missing from the running system.
    public static let symbols: [String] = [
        "folder.fill", "star.fill", "heart.fill", "bolt.fill", "flame.fill", "sparkles",
        "book.fill", "briefcase.fill", "gamecontroller.fill", "music.note", "camera.fill", "video.fill",
        "paintbrush.fill", "hammer.fill", "wrench.and.screwdriver.fill", "globe", "terminal.fill", "envelope.fill",
        "calendar", "clock.fill", "map.fill", "airplane", "car.fill", "house.fill",
        "gift.fill", "tag.fill", "bookmark.fill", "graduationcap.fill", "cup.and.saucer.fill", "fork.knife",
        "pawprint.fill", "leaf.fill", "sun.max.fill", "moon.stars.fill", "cloud.fill", "umbrella.fill",
        "lightbulb.fill", "puzzlepiece.fill", "shield.fill", "key.fill", "lock.fill", "magnifyingglass",
        "chart.bar.fill", "doc.text.fill", "photo.fill", "film.fill", "tv.fill", "headphones",
        "mic.fill", "speaker.wave.2.fill", "printer.fill", "externaldrive.fill", "cpu", "memorychip",
        "network", "wifi", "link", "paperclip", "pencil", "scissors",
        "ruler", "testtube.2", "stethoscope", "cross.case.fill", "pills.fill", "figure.run",
        "bicycle", "cart.fill", "bag.fill", "creditcard.fill", "banknote.fill", "building.columns.fill",
        "building.2.fill", "storefront.fill", "dice.fill", "trophy.fill", "crown.fill", "diamond.fill",
        "wand.and.stars", "flag.fill", "checkmark.seal.fill", "gearshape.fill", "trash.fill", "archivebox.fill",
        "tray.fill", "newspaper.fill", "books.vertical.fill", "backpack.fill", "paintpalette.fill", "eyedropper",
        "shippingbox.fill", "football.fill", "basketball.fill", "tennis.racket", "wallet.pass.fill", "mail.fill",
        "message.fill", "phone.fill", "location.fill"
    ]

    public static let emojis: [String] = [
        "📁", "📂", "⭐️", "❤️", "🔥", "⚡️", "✨", "🎯", "🏆", "🎮", "🎲", "🎵", "🎧", "🎬", "📷", "📹",
        "💻", "🖥️", "⌨️", "🛠️", "🧰", "🔧", "📚", "📖", "✏️", "📝", "🎨", "🖌️", "🧪", "🔬", "🧭", "🗺️",
        "🧳", "☕️", "🍎", "🍔", "🍜", "🎁", "🏠", "🏢", "🚗", "✈️", "🚀", "🛰️", "🌍", "🌙", "☀️", "🌧️",
        "🌈", "❄️", "🌱", "🌲", "🌸", "🍀", "🐱", "🐶", "🐻", "🐼", "🦊", "🐟", "🦋", "🔑", "🔒", "💡",
        "📌", "📎", "📅", "⏰", "💰", "🛒", "🏦", "🏥", "🎓", "💼", "🤖", "👾", "♟️", "🎸", "🎹", "🏀",
        "⚽️", "🎾"
    ]

    public static func colorHex(_ id: String) -> UInt32 {
        colors.first { $0.id == id }?.hex
            ?? colors.first { $0.id == defaultColorID }?.hex
            ?? 0x0A6FE0
    }

    public static func colorNameKey(_ id: String) -> L10nKey {
        colors.first { $0.id == id }?.nameKey ?? .colorBlue
    }
}

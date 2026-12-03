import Foundation

public enum FileNames {
    public static func validComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255 &&
        name.rangeOfCharacter(from: .controlCharacters) == nil &&
        !name.contains("/") && !name.contains("\\") && !name.contains(":")
    }

    public static func valid(_ name: String) -> Bool {
        validComponent(name) && name.lowercased().hasSuffix(".svg") && name.count > 4
    }

    public static func folded(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func unique(_ name: String, excluding names: inout Set<String>) -> String {
        let base = stem(name)
        var candidate = name
        var index = 2
        while names.contains(folded(candidate)) {
            let remainder = " (\(index)).svg"
            var prefix = base
            while prefix.utf8.count + remainder.utf8.count > 255 { prefix.removeLast() }
            candidate = prefix + remainder
            index += 1
        }
        names.insert(folded(candidate))
        return candidate
    }

    public static func stem(_ name: String) -> String {
        name.lowercased().hasSuffix(".svg") ? String(name.dropLast(4)) : name
    }
}

public struct RenameRule: Sendable {
    public var prefix = ""
    public var suffix = ""
    public var find = ""
    public var replacement = ""
    public var lowercase = false
    public var hyphens = false
    public var webSafe = false
    public var numbered = false
    public var start = 1

    public init() {}

    public func name(for name: String, index: Int) -> String {
        var stem = FileNames.stem(name)
        if !find.isEmpty { stem = stem.replacingOccurrences(of: find, with: replacement) }
        stem = prefix + stem + suffix
        if lowercase { stem = stem.lowercased() }
        if hyphens { stem = stem.replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression) }
        if webSafe {
            stem = stem.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .init(identifier: "en_US_POSIX"))
                .lowercased().replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        if numbered { stem += String(format: "-%02d", min(max(start, 0), 999_999) + index) }
        return stem + ".svg"
    }
}

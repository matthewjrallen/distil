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
        return reserve(name, excluding: &names) { fitting(base, suffix: " (\($0)).svg") }
    }

    public static func duplicate(_ name: String, excluding names: inout Set<String>) -> String {
        let base = stem(name)
        let family = base.replacingOccurrences(of: #"(?i)-copy(?:-[0-9]+)?$"#, with: "", options: .regularExpression)
        let prefix = family.isEmpty ? base : family
        return reserve(fitting(prefix, suffix: "-copy.svg"), excluding: &names) {
            fitting(prefix, suffix: "-copy-\($0).svg")
        }
    }

    private static func reserve(_ first: String, excluding names: inout Set<String>,
                                next: (Int) -> String) -> String {
        var candidate = first
        var index = 2
        while !names.insert(folded(candidate)).inserted {
            candidate = next(index)
            index += 1
        }
        return candidate
    }

    private static func fitting(_ stem: String, suffix: String) -> String {
        var prefix = stem
        while prefix.utf8.count + suffix.utf8.count > 255 { prefix.removeLast() }
        return prefix + suffix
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

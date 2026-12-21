import Foundation

/// Matches each preset to its family in the Codex model catalog.
public enum CodexPreset: String, CaseIterable {
    case easy = "luna"
    case medium = "terra"
    case hard = "sol"
    case complex = "astra"

    public var title: String {
        switch self {
        case .easy: "Easy"
        case .medium: "Medium"
        case .hard: "Hard"
        case .complex: "Complex"
        }
    }

    public func matches(_ slug: String) -> Bool {
        slug.hasSuffix("-" + rawValue)
    }

    public func defaultModel(in slugs: [String]) -> String? {
        let preferred: String?
        switch self {
        case .easy, .medium: preferred = nil
        case .hard: preferred = "gpt-6.2-sol"
        case .complex: preferred = "gpt-6.3-astra"
        }
        return slugs.first { $0 == preferred } ?? slugs.first(where: matches)
    }
}

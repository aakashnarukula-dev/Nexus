import Foundation

/// Resolves presets against the models currently advertised by Codex.
public enum CodexPresets {
    public static func resolve(_ slugs: [String]) -> [String?] {
        [slugs.first(where: { $0.hasSuffix("-luna") }),
         slugs.first(where: { $0.hasSuffix("-terra") }),
         slugs.first(where: { $0 == "gpt-6.2-sol" }),
         slugs.first(where: { $0 == "gpt-6.3-astra" })]
    }
}

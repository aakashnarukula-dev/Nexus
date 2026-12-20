import Foundation

public enum Assistant: String, Codable, CaseIterable, Sendable {
    case claude, codex

    public var title: String { self == .claude ? "Claude" : "Codex (ChatGPT)" }
    public var command: String { self == .claude ? PaneEnv.claudeCommand : PaneEnv.codexCommand() }
}

/// App settings (`settings.json`).
public struct Settings: Codable, Equatable, Sendable {
    public var fontSize: Double = 14
    public var assistant: Assistant = .claude
    public var askForAssistant: Bool = true
    public static let defaultScrollbackLines = 2_500
    public static let maxScrollbackLines = 10_000
    public var scrollbackLines: Int = Self.defaultScrollbackLines

    public var scrollbackLimit: Int {
        min(Self.maxScrollbackLines, max(0, scrollbackLines))
    }

    private enum CodingKeys: String, CodingKey { case fontSize, assistant, askForAssistant, scrollbackLines }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fontSize = try values.decodeIfPresent(Double.self, forKey: .fontSize) ?? 14
        assistant = try values.decodeIfPresent(Assistant.self, forKey: .assistant) ?? .claude
        askForAssistant = try values.decodeIfPresent(Bool.self, forKey: .askForAssistant) ?? true
        scrollbackLines = (try? values.decode(Int.self, forKey: .scrollbackLines)) ?? Self.defaultScrollbackLines
    }

    public init() {}

    public static func load(_ paths: NexusPaths) -> Settings {
        guard let data = try? Data(contentsOf: paths.settings),
              let s = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return s
    }

    public func save(_ paths: NexusPaths) throws {
        try FileManager.default.createDirectory(at: paths.home, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: paths.settings, options: .atomic)
    }
}

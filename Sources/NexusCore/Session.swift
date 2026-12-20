import Foundation

/// What was open (`session.json`): each window's frame and, per terminal, its folder and the
/// assistant conversation running there. Kept current while Nexus runs, so a force quit or crash
/// leaves it behind for the next launch to reopen.
public struct SessionState: Codable, Equatable, Sendable {
    public struct Pane: Codable, Equatable, Sendable {
        public var cwd: String
        public var claudeSession: String?
        public var codexSession: String?
        public var assistant: Assistant?
        public var isPinned: Bool

        public init(cwd: String, claudeSession: String?, assistant: Assistant? = .claude,
                    codexSession: String? = nil, isPinned: Bool = false) {
            self.cwd = cwd
            self.claudeSession = claudeSession
            self.assistant = assistant
            self.codexSession = codexSession
            self.isPinned = isPinned
        }

        private enum CodingKeys: String, CodingKey { case cwd, claudeSession, codexSession, assistant, isPinned }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            cwd = try values.decode(String.self, forKey: .cwd)
            claudeSession = try values.decodeIfPresent(String.self, forKey: .claudeSession)
            codexSession = try values.decodeIfPresent(String.self, forKey: .codexSession)
            isPinned = try values.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
            // Old sessions omitted this key for Claude; explicit null now means a plain shell.
            assistant = values.contains(.assistant)
                ? try values.decodeIfPresent(Assistant.self, forKey: .assistant) : .claude
        }

        public func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(cwd, forKey: .cwd)
            try values.encodeIfPresent(claudeSession, forKey: .claudeSession)
            try values.encodeIfPresent(codexSession, forKey: .codexSession)
            try values.encode(assistant, forKey: .assistant)
            if isPinned { try values.encode(isPinned, forKey: .isPinned) }
        }
    }

    public struct Window: Codable, Equatable, Sendable {
        public var frame: [Double]  // x, y, width, height
        public var panes: [Pane]
        public var columns: [Int]?
        public var selectedTab: Int?  // nil means pane view

        public init(frame: [Double], panes: [Pane], columns: [Int]? = nil, selectedTab: Int? = nil) {
            self.frame = frame
            self.panes = panes
            self.columns = columns
            self.selectedTab = selectedTab
        }
    }

    public var windows: [Window]

    public init(windows: [Window]) { self.windows = windows }

    /// The saved conversation ids that pass `canResume` (e.g. have a transcript), in order.
    public func conversations(where canResume: (String) -> Bool) -> [String] {
        windows.flatMap(\.panes).compactMap(\.claudeSession).filter(canResume)
    }

    public static func load(_ paths: NexusPaths) -> SessionState? {
        guard let data = try? Data(contentsOf: paths.session) else { return nil }
        return try? JSONDecoder().decode(SessionState.self, from: data)
    }

    /// Writes the file if it differs from what is there. True if it wrote.
    @discardableResult
    public func save(_ paths: NexusPaths) throws -> Bool {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(self)
        if (try? Data(contentsOf: paths.session)) == data { return false }
        try FileManager.default.createDirectory(at: paths.home, withIntermediateDirectories: true)
        try data.write(to: paths.session, options: .atomic)
        return true
    }
}

/// Claude Code's own records (in `~/.claude`, or `$CLAUDE_CONFIG_DIR`): which conversation a
/// running `claude` process is in, and whether a conversation was saved.
public struct ClaudeSessions: Sendable {
    public struct Running: Equatable, Sendable {
        public let id: String
        public let cwd: String
        /// Answering, or waiting for the user (a permission prompt); false when idle at its prompt.
        public var working: Bool { status.map { $0 != "idle" } ?? true }
        public var activelyWorking: Bool { status == "busy" }
        let status: String?
    }

    public let configDir: URL

    public init(configDir: URL) { self.configDir = configDir }

    public init(env: [String: String] = ProcessInfo.processInfo.environment) {
        if let d = env["CLAUDE_CONFIG_DIR"], !d.isEmpty {
            configDir = URL(fileURLWithPath: d)
        } else {
            configDir = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory()).appendingPathComponent(".claude")
        }
    }

    /// The conversation of the `claude` process `pid`, from `sessions/<pid>.json` (which Claude
    /// keeps current, including after `/clear`).
    public func running(pid: Int32) -> Running? {
        let url = configDir.appendingPathComponent("sessions/\(pid).json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["pid"] as? NSNumber)?.int32Value == pid,
              let id = obj["sessionId"] as? String, Self.isSessionId(id),
              let cwd = obj["cwd"] as? String else { return nil }
        return Running(id: id, cwd: cwd, status: obj["status"] as? String)
    }

    /// Claude writes a conversation to `projects/<folder>/<id>.jsonl` once it has a message;
    /// one that never got a message can't be resumed.
    public func hasTranscript(id: String) -> Bool {
        guard Self.isSessionId(id) else { return false }
        let projects = configDir.appendingPathComponent("projects")
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []
        return dirs.contains {
            FileManager.default.fileExists(atPath: projects.appendingPathComponent("\($0)/\(id).jsonl").path)
        }
    }

    public static func resumeCommand(id: String) -> String {
        "\(PaneEnv.claudeCommand) --resume \(id)"
    }

    /// Session ids are UUIDs; anything else is never typed into a shell.
    static func isSessionId(_ s: String) -> Bool {
        UUID(uuidString: s) != nil
    }
}

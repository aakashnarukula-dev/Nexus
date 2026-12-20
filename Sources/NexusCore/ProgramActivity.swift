public enum ProgramActivity {
    /// OSC 7501's root record describes the foreground program as a whole.
    public static func isWorking(in report: String) -> Bool? {
        let fields = report.split(separator: ":")
        guard !fields.contains(where: { $0.hasPrefix("id=") }),
              let state = fields.first(where: { $0.hasPrefix("state=") })?.dropFirst(6) else { return nil }
        switch state {
        case "working": return true
        case "idle", "blocked", "done", "error", "clear": return false
        default: return nil
        }
    }
}

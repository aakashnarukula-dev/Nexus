import Foundation

/// How a pane's shell is started: the user's own login shell and environment, as Terminal.app
/// would give it, with Claude run as the first command.
public enum PaneEnv {
    public static let claudeCommand = "claude --dangerously-skip-permissions"

    /// Full Access for both fresh Codex panes and restored conversations.
    public static func codexCommand(resuming: Bool = false, sessionID: String? = nil) -> String {
        let validID = sessionID.flatMap { UUID(uuidString: $0) != nil ? $0 : nil }
        var command = resuming ? "codex resume" : "codex"
        if resuming, let validID { command += " \(validID)" }
        // Per-invocation title transport; leave the user's global Codex configuration alone.
        command += " --dangerously-bypass-approvals-and-sandbox -c 'tui.terminal_title=[\"session-id\",\"thread-name\"]' --model gpt-6.2-sol -c 'model_reasoning_effort=\"high\"' -c 'service_tier=\"fast\"'"
        // An empty/deleted chat may have emitted a title but have no resumable history.
        // Fall back once on CLI failure, never on a user interrupt (130) or successful exit.
        if resuming, validID != nil {
            command += "; if [ \"$?\" -eq 1 ]; then \(codexCommand(resuming: true)); fi"
        }
        return command
    }

    /// A launch selected in the Codex dialog, independent of the global Codex config.
    public static func selectedCodexCommand(model: String, effort: String, fast: Bool, resume: Bool) -> String {
        func quote(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let tier = fast ? "fast" : "default"
        return "codex\(resume ? " resume" : "") --dangerously-bypass-approvals-and-sandbox -c 'tui.terminal_title=[\"session-id\",\"thread-name\"]' --model \(quote(model)) -c \(quote("model_reasoning_effort=\"\(effort)\"")) -c 'service_tier=\"\(tier)\"'"
    }

    /// Variables other terminals (or a Claude session) set to describe themselves. Passing them on
    /// would make tools in the pane think they run inside that terminal.
    static func isLauncherVar(_ k: String) -> Bool {
        k == "CLAUDECODE" || k.hasPrefix("CLAUDE_CODE_") || k == "SHLVL"
            || ["TERM_PROGRAM_VERSION", "TERM_SESSION_ID", "TMUX", "TMUX_PANE", "STY", "WINDOWID"].contains(k)
            || ["ITERM_", "VSCODE_", "KITTY_", "WEZTERM_", "GHOSTTY_", "ALACRITTY_", "WARP_"].contains { k.hasPrefix($0) }
    }

    /// `locale` is the user's region identifier (e.g. "en_IN"), used for LANG when none is set.
    public static func build(base: [String: String], locale: String? = Locale.current.identifier,
                             assistant: Assistant? = nil) -> [String: String] {
        var env = base
        for k in env.keys where isLauncherVar(k) { env[k] = nil }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        // Codex uses terminal colors to distinguish its composer and submitted prompts.
        if assistant == .codex { env.removeValue(forKey: "NO_COLOR") }
        env["TERM_PROGRAM"] = "Nexus"
        // Finder-launched apps get no LANG; Terminal.app derives one from the region.
        if env["LANG"]?.isEmpty ?? true {
            let candidate = locale.map { "\($0).UTF-8" }
            let exists = candidate.map { FileManager.default.fileExists(atPath: "/usr/share/locale/\($0)") } ?? false
            env["LANG"] = exists ? candidate! : "en_US.UTF-8"
        }
        return env
    }

    public struct Launch: Equatable {
        public let args: [String]
        public let execName: String
        public let env: [String: String]
        public let initialInput: String?
    }

    /// zsh runs or prefills `firstCommand` at its first prompt after normal login startup.
    /// Other shells run submitted commands through `-c` and receive prefills as terminal input
    /// without a newline.
    public static func launch(shell: String, firstCommand: String, zdotdir: String, userZdotdir: String?,
                              submitFirstCommand: Bool = true) -> Launch {
        let name = (shell as NSString).lastPathComponent
        guard !firstCommand.isEmpty else {
            return Launch(args: [], execName: "-" + name, env: [:], initialInput: nil)
        }
        if name == "zsh", !zdotdir.isEmpty || submitFirstCommand {
            var env = ["ZDOTDIR": zdotdir, "NEXUS_FIRST_COMMAND": firstCommand]
            if let userZdotdir { env["NEXUS_USER_ZDOTDIR"] = userZdotdir }
            if !submitFirstCommand { env["NEXUS_PREFILL_ONLY"] = "1" }
            return Launch(args: [], execName: "-" + name, env: env, initialInput: nil)
        }
        if !submitFirstCommand {
            return Launch(args: [], execName: "-" + name, env: [:], initialInput: firstCommand)
        }
        let quoted = "'" + shell.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let executable = firstCommand.split(separator: " ").first.map(String.init) ?? ""
        let guarded = ["claude", "codex"].contains(executable)
            ? "if command -v \(executable) >/dev/null 2>&1; then \(firstCommand); "
              + "else printf '\\033[2m\(executable) not found — plain shell\\033[0m\\n'; fi"
            : firstCommand
        return Launch(args: ["-l", "-i", "-c", "\(guarded); exec \(quoted) -l -i"], execName: "-" + name, env: [:], initialInput: nil)
    }

    /// The user's login shell from the account database, else zsh.
    public static func loginShell(passwdShell: String? = currentUserShell()) -> String {
        if let s = passwdShell, FileManager.default.isExecutableFile(atPath: s) { return s }
        return "/bin/zsh"
    }

    public static func currentUserShell() -> String? {
        guard let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell else { return nil }
        return String(cString: sh)
    }
}

/// A one-file ZDOTDIR that hands zsh straight back to the user's own startup files, then types the
/// first command at the first prompt (as if the user typed it).
public enum ZshIntegration {
    public static let zshenv = #"""
    # Nexus: give zsh back the user's own startup files, then put one command at the first prompt.
    if [[ -n "${NEXUS_USER_ZDOTDIR-}" ]]; then ZDOTDIR="$NEXUS_USER_ZDOTDIR"; else unset ZDOTDIR; fi
    unset NEXUS_USER_ZDOTDIR
    [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]] && source "${ZDOTDIR:-$HOME}/.zshenv"

    if [[ -o interactive && -n "${NEXUS_FIRST_COMMAND-}" ]]; then
      typeset -g _nexus_first="$NEXUS_FIRST_COMMAND"
      typeset -g _nexus_prefill="${NEXUS_PREFILL_ONLY-}"
      unset NEXUS_FIRST_COMMAND NEXUS_PREFILL_ONLY
      # Set up after the user's .zshrc (first precmd), so their own line-init widgets stay intact.
      _nexus_arm() {
        precmd_functions=(${precmd_functions:#_nexus_arm})
        autoload -Uz add-zle-hook-widget
        zle -N _nexus_type_first
        add-zle-hook-widget zle-line-init _nexus_type_first
      }
      _nexus_type_first() {
        add-zle-hook-widget -d zle-line-init _nexus_type_first
        if [[ -n "$_nexus_prefill" ]]; then
          BUFFER="$_nexus_first"
          CURSOR=$#BUFFER
        elif [[ "$_nexus_first" == claude* ]] && (( ! $+commands[claude] )); then
          zle -M 'claude not found — plain shell'
        elif [[ "$_nexus_first" == codex || "$_nexus_first" == codex\ * ]] && (( ! $+commands[codex] )); then
          zle -M 'codex not found — install Codex CLI, then run codex'
        else
          BUFFER="$_nexus_first"
          zle accept-line
        fi
        unset _nexus_first _nexus_prefill
      }
      precmd_functions+=(_nexus_arm)
    fi
    """# + "\n"

    /// Writes `.zshenv` into `dir` and returns `dir`.
    public static func write(to dir: URL) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try zshenv.write(to: dir.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
        return dir
    }
}

/// ⌘K, as in Terminal.app: clear the screen and scrollback, then ask the program to redraw.
public enum TerminalClear {
    /// Fed to the terminal display (not the program): home, erase screen, erase scrollback.
    public static let localSequence = "\u{1b}[H\u{1b}[2J\u{1b}[3J"
    /// Sent to the program: Ctrl-L, which zsh and Claude both answer by redrawing.
    public static let redrawKey: [UInt8] = [0x0c]
}

/// Files dropped on a terminal, typed as Terminal.app types them: each path with shell
/// characters backslash-escaped, separated by spaces, plus a trailing space.
public enum DroppedFiles {
    static let special = Set(#" \'"$`!&*()[]{};<>?|#~"#.map { $0 }).union(["\t"])

    public static func text(for paths: [String]) -> String {
        paths.map { path in
            path.map { special.contains($0) ? "\\\($0)" : String($0) }.joined()
        }.joined(separator: " ") + " "
    }
}

/// Terminal titles as text for a sentence: Claude puts a status symbol in front of its title
/// ("✳ Fix login bug", "◑ …" while working), which is dropped.
public enum PaneTitle {
    public static func plain(_ title: String) -> String {
        guard let first = title.unicodeScalars.first, title.count > 2,
              !CharacterSet.alphanumerics.union(.punctuationCharacters).contains(first),
              title.dropFirst().first == " " else { return title }
        return String(title.dropFirst(2))
    }

    public static func tabLabel(_ title: String) -> String {
        let name = plain(title)
        let limit = 32
        guard name.count > limit, !name.hasPrefix("/"), !name.hasPrefix("~/") else { return name }
        let prefix = name.prefix(limit - 1)
        if let space = prefix.lastIndex(where: \.isWhitespace), prefix[..<space].count >= 24 {
            return prefix[..<space] + "…"
        }
        return prefix + "…"
    }
}

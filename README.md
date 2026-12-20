# Nexus

A fast, pitch-black macOS app that groups up to six normal terminals in one window. Each
terminal is exactly what Terminal.app gives you — your login shell started the same way, your
environment, your `gh`/git/vercel logins — with Claude Code or OpenAI Codex (sign in with your ChatGPT account).
On a fresh launch, choose Claude Code or Codex (ChatGPT). If you use Codex, Nexus shows the session chooser before opening a terminal, even when Codex is your default assistant. Ctrl-Z / `fg` work on the assistant. Quit it to return to your shell.

![Four Claude terminals in one Nexus window, each header named after its task](docs/screenshots/four-terminals.png)

## Use

| Key | Action |
|---|---|
| `⌘N` / `+` | New terminal (the 7th opens a new window) |
| `⌘⌥N` | New Claude terminal |
| `⌘⌃N` | New Codex terminal (ChatGPT) |
| `⌘⇧N` | Open the Codex session chooser |
| `⌘W` | Close terminal (asks first if it holds a Claude conversation or something is working) |
| `⌘K` | Clear |
| `⌘C` / `⌘V` | Copy / paste |
| `⌘`-click | Open a link |
| Drop files | Types their paths, escaped like Terminal (Claude attaches dropped images) |
| `⌘1`…`⌘6` | Focus terminal |
| `⌘⌥←↑↓→` | Move focus |
| `⌘+` / `⌘-` / `⌘0` | Font bigger / smaller / default (14 pt) |

Use the layout icon at the top right, or **View > Switch Layout**, to switch between
panes and tabs. Tabs show one terminal at a time. Click a tab or press `⌘1`…`⌘6` to
switch terminals. Drag a tab left or right to reorder it, or pull it below the tab strip
or outside the window to open it in its own window. The dot pulses green while the assistant
works and turns gray when it stops. Running sessions keep going in both layouts, and returning
to pane view restores the grid arrangement.

Right-click a tab and choose **Pin Tab** to move it to the front and mark it with a pin icon.
Nexus automatically reopens the saved workspace when it contains a pinned tab and starts on a
pinned conversation. Right-click and choose **Unpin Tab** to remove the pin.

Layout follows the count: 1 full, 2 side by side, 3 side by side.
Terminals 4–6 fill the empty lower slots from left to right. Drag a lower terminal by its
header onto any part of a full-height pane in this three-column layout to place it beneath
that pane. The top terminals keep their columns. Adding another terminal fills the next
empty lower slot. Drag the gaps to resize. Closing either pane in a stacked column
expands its sibling to the full height while other columns keep their sizes.
Drag a terminal by its header onto the lower half of a full-height pane to stack it below.
With two terminals this creates one stacked column. With three side-by-side terminals it
leaves one stacked column and one full-height pane. Drop in the center of a stacked pane
to fill its column and move the displaced panes into nearby columns with room. Drop on a
header to exchange places, or near the top of the content to stack above.
Neighbors preview their new places while you drag. Move outside the grid to detach, or drag into another Nexus
window with room to attach. An orange insertion preview shows where it will land, and the
floating pane animates into that slot on release. A single-terminal window can reattach too;
its empty window closes. Drag back inside the original grid to return, or press Escape to
cancel. No modifier key is needed. The terminal and its running conversation keep going.

![Three terminals manually arranged with two stacked on the left and one on the right](docs/screenshots/three-terminals.png)

New terminals start in `~/Developer` (home if it doesn't exist). Scrollback: 10,000 lines.
The cursor is a blinking line. The selected terminal has an orange border. There is no scroll bar; scroll with the trackpad.
Each header shows the folder while the shell is in front, otherwise the running program's
own title — for Claude, the task it is working on, renamed as the task changes.
Closing the last window keeps Nexus running, like Terminal; click the Dock icon for a new one.

**Reopening.** Nexus keeps a record of what is open (`~/Library/Application Support/Onyx/session.json`,
updated every 2 s). After quitting or a crash, it can bring back the same windows, terminals and
order. If there are no pins, Nexus asks before reopening the saved conversations. **Reopen** restores them directly, skipping the Codex session chooser. Each Claude
terminal returns to its conversation
(`claude --dangerously-skip-permissions --resume <id>`, in the folder Claude ran in). Which conversation
a terminal holds is read from Claude's own `~/.claude/sessions/<pid>.json`, so a Claude you
started yourself, or one after `/clear`, is followed too. A conversation with no messages yet
starts fresh. Other programs such as dev servers and SSH sessions don't come back. Windows you close on purpose stay closed.

Fresh Codex launches, **Start Fresh**, and `⌘⇧N` use the same session chooser. The defaults are **New conversation**, **Medium** (Terra), **High** reasoning effort, and **Fast mode** on. Simple selects Luna and Complex selects GPT-6.2 Sol. Each preset starts with High effort. The model menu also offers other available models. Choose **Resume** to open the Codex conversation picker. Cancelling at startup leaves the saved workspace intact.

In the Codex chooser, **⌘W** or **Esc** cancels setup and leaves existing terminals open. **⌘Q** quits Nexus with the usual checks for running commands.

By default, fresh launches, `⌘N`, and `+` ask which assistant to use.
Choose **Shell > New Shell Terminal** for an empty prompt. Check
**Use this assistant automatically next time** to skip the picker for future terminals.
Turn **Shell > Ask When Opening a Terminal** back on to show it again.
**Shell > Default Assistant > Claude / Codex (ChatGPT)** sets the assistant used when the picker is off. Use **Shell > New Claude Terminal** or
**New Codex Terminal (ChatGPT)** to mix both in one window without changing the default.
New and restored assistant terminals start in **YOLO mode**. Codex uses
`--dangerously-bypass-approvals-and-sandbox` (Full Access). Claude Code uses
`--dangerously-skip-permissions` (Bypass Permissions). Both can run commands and
edit files with your macOS account’s access without asking for tool approval.
Claude Code may ask you to accept Bypass Permissions on first use.
Codex terminals opened without the session chooser, including restored panes, use GPT-6.2 Sol, High reasoning effort, and Fast speed.

Saved Codex panes reopen `codex resume <id> --dangerously-bypass-approvals-and-sandbox`
in their saved folder, returning each pane to its own conversation, even when several panes
share a folder. Nexus captures Codex's session ID through its terminal title using a
per-launch `tui.terminal_title` override. Tabs show a short version of the Codex conversation
title when it is available. Shortened IDs are resolved against Codex's own local snapshot filenames
and session index, only when there is a unique match.
Older saved panes without IDs, unsupported CLI versions, or conversations whose ID cannot
be resolved still open the conversation picker. If an exact resume fails (for example, an empty
or deleted chat), Nexus falls back to the picker once. Choose the conversation once in the updated
app so Nexus can remember it. Claude's automatic conversation restore remains unchanged.
File drops paste paths; image attachment behavior depends on the CLI.

## Install

Needs macOS 14 or newer and Apple's Command Line Tools (`xcode-select --install`) or Xcode.
For terminals to start Claude, install [Claude Code](https://docs.claude.com/en/docs/claude-code)
so `claude` is on your PATH. For ChatGPT, install [Codex CLI](https://learn.chatgpt.com/docs/cli)
(`npm install -g @openai/codex`), run `codex`, and select **Sign in with ChatGPT**.
Both CLIs use your existing local login. If the selected CLI is missing, Nexus leaves a plain shell
with a message; install the CLI and run `claude` or `codex` there.

```
git clone https://github.com/aakashnarukula-dev/Nexus.git
cd Nexus
scripts/bundle.sh          # builds (first time takes a few minutes, ~8 on a MacBook Air), installs /Applications/Nexus.app, pins it to the Dock
open /Applications/Nexus.app
```

Optional, once per Mac: `scripts/make-signing-cert.sh` adds a self-signed "Nexus Local Signing"
certificate to your keychain (the first build after asks you to allow codesign to use it — enter
your password, click Always Allow). Builds are then signed with it, so macOS keeps Nexus's
permissions (microphone for Claude's voice input, folders) across updates instead of asking again.

The install pins Nexus to the Dock once (it never adds a second icon); set `NEXUS_NO_DOCK=1` to skip that.

On first launch, choose which permissions to give tools running in Nexus. Click **Done** to skip setup. Reopen the guide anytime from **Nexus > Permissions…**. With the guide focused, **⌘W** closes just the guide and **⌘Q** quits Nexus with the usual checks for active terminals.

While the guide is open, Nexus rechecks access every second. A green checkmark shows access that Nexus can verify. Opening a settings page alone never adds a checkmark.

- **Open** beside **Device Control and Data Access** (Accessibility on older Macs) asks macOS to list Nexus again if you removed it. You decide whether to enable access. The guide stays where you placed it.
- If Nexus is missing from that list or **Full Disk Access**, drag the Nexus icon into the list or use **+** to select the installed app.
- Choose **Request** beside **Screen & System Audio Recording** to ask macOS for access. This does not start a recording. If macOS has already recorded a decision, follow the link to review access in System Settings. While the guide is open, a short-lived Nexus process checks the permission each second. This lets the checkmark update without restarting Nexus. If an already-running tool still needs a restart to use the permission, save its work first. Once granted, **Manage** opens that page.
- **Full Disk Access** is an estimate based on opening protected Time Machine settings without reading their contents. If that check is unavailable, confirm access in System Settings.
- Under **Files & Folders**, choose **Check** to verify Desktop, Documents or Downloads. macOS may ask for permission. Nexus rechecks folders you selected during this run when you reopen the guide. Full Disk Access also covers these folders.
- For **Automation**, choose **Request**, then select a running browser, Finder or System Events. Open the target app first if it is missing. macOS handles each app separately. Use **Automation Settings…** in the same menu to review past decisions. Browser extensions and separate helpers may need their own setup.
- Choose **Request** beside **Microphone** for voice input. If macOS asks you to restart Nexus, finish active terminal work before quitting.

Built on your Mac, so Gatekeeper doesn't block it. To update: `git pull && scripts/bundle.sh`
(quit Nexus first). To uninstall: delete `/Applications/Nexus.app` and
`~/Library/Application Support/Onyx`.

New terminals start in `~/Developer`, or your home folder if that doesn't exist.

Each terminal keeps up to 2,500 lines of scrollback in memory by default. To change the
limit, set `"scrollbackLines"` in `~/Library/Application Support/Onyx/settings.json` while
Nexus is closed. Use 0 to disable scrollback or up to 10,000 for a longer history.

## Build

```
scripts/test.sh      # unit tests (Swift Testing)
scripts/bundle.sh    # release build -> /Applications/Nexus.app
```

Use `scripts/bundle.sh --clean-build-cache` to reclaim SwiftPM build space after installation.
The next build will compile from scratch.

SwiftTerm v1.20.0 is vendored in `Vendor/SwiftTerm` with its Metal shader left out of the
build (the Command Line Tools have no `metal` compiler; Nexus uses the CoreText renderer).
One patch: `CSI 0 SP q` restores the user's cursor shape (Nexus's blinking line) instead of a block.

Test hooks (inert unless set): `NEXUS_PANE_COMMAND`, `NEXUS_SNAPSHOT` + `NEXUS_SCRIPT`,
`NEXUS_TIMING` — see `Sources/Nexus/DebugHooks.swift`.

## License

MIT — see `LICENSE`. SwiftTerm (in `Vendor/SwiftTerm`) keeps its own MIT license.

Existing installations retain the Onyx application-support directory to preserve saved workspaces and settings. Nexus has a new app identifier, so macOS may ask for permissions again. The installer also accepts the existing Onyx signing certificate.

import Foundation
import Testing
@testable import NexusCore

struct SettingsTests {
    @Test func defaultFontIsFourteenPoints() {
        #expect(Settings().fontSize == 14)
        #expect(Settings().askForAssistant)
    }

    @Test func corruptFileGivesDefaults() throws {
        let paths = tempPaths()
        try FileManager.default.createDirectory(at: paths.home, withIntermediateDirectories: true)
        try "{not json".write(to: paths.settings, atomically: true, encoding: .utf8)
        #expect(Settings.load(paths) == Settings())
    }

    /// settings.json written by the earlier version (with account fields) still loads.
    @Test func olderFileStillLoads() throws {
        let paths = tempPaths()
        try FileManager.default.createDirectory(at: paths.home, withIntermediateDirectories: true)
        try #"{"activeGitHub":"x","fontSize":15,"vercelLabels":[]}"#.write(to: paths.settings, atomically: true, encoding: .utf8)
        #expect(Settings.load(paths).fontSize == 15)
        #expect(Settings.load(paths).assistant == .claude)
        #expect(Settings.load(paths).askForAssistant)
        #expect(Settings.load(paths).scrollbackLimit == 2_500)
    }

    @Test func scrollbackIsBoundedWithoutDiscardingOtherSettings() throws {
        let decoder = JSONDecoder()
        let negative = try decoder.decode(Settings.self, from: Data(#"{"scrollbackLines":-1}"#.utf8))
        let excessive = try decoder.decode(Settings.self, from: Data(#"{"scrollbackLines":90000}"#.utf8))
        let invalid = try decoder.decode(Settings.self, from: Data(#"{"scrollbackLines":"bad","fontSize":16}"#.utf8))
        #expect(negative.scrollbackLimit == 0)
        #expect(excessive.scrollbackLimit == 10_000)
        #expect(invalid.scrollbackLimit == 2_500)
        #expect(invalid.fontSize == 16)
    }

    @Test func roundTrip() throws {
        let paths = tempPaths()
        var s = Settings()
        s.fontSize = 16
        s.assistant = .codex
        s.askForAssistant = false
        s.scrollbackLines = 5_000
        try s.save(paths)
        #expect(Settings.load(paths) == s)
    }
}

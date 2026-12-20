import Foundation
@testable import NexusCore

/// A fresh NEXUS_HOME under the temp dir.
func tempPaths() -> NexusPaths {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-\(UUID().uuidString)")
    return NexusPaths(env: ["NEXUS_HOME": dir.path])
}

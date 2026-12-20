import Darwin
import Foundation
import SwiftTerm
import Testing

@MainActor
struct LocalProcessTests {
    @Test func burstOutputResumesInOrderAfterMainQueueStalls() async throws {
        let receiver = OutputReceiver()
        let process = LocalProcess(delegate: receiver)
        let lineCount = 30_000
        let text = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        // Keep the PTY open after writing so this exercises backpressure independently of EOF.
        let command = "awk 'BEGIN { for (i = 0; i < \(lineCount); i++) printf \"%06d:\(text)\", i }'; read -r line"
        process.startProcess(executable: "/bin/sh", args: ["-c", command])
        defer { process.terminate() }
        try #require(process.running)

        // Let the producer fill the queue before the main queue can receive output.
        usleep(150_000)
        let byteCount = lineCount * (7 + text.utf8.count)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while receiver.bytes.count < byteCount, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let expected = (0..<lineCount).map { String(format: "%06d:", $0) + text }.joined()
        #expect(receiver.bytes == Data(expected.utf8))
    }
}

@MainActor
private final class OutputReceiver: @preconcurrency LocalProcessDelegate {
    var bytes = Data()

    func dataReceived(slice: ArraySlice<UInt8>) {
        bytes.append(contentsOf: slice)
    }

    func getWindowSize() -> winsize { winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0) }
    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {}
}

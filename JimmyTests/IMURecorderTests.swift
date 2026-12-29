import XCTest
@testable import Jimmy

final class IMURecorderTests: XCTestCase {
    func testRecorderWritesExpectedCSVAndJSONLSchemaWithSetIndex() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy_imu_tests_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let recorder = IMURecorder(directory: tempDir)
        _ = try recorder.startSession(tag: "unit")

        for i in 0..<75 {
            recorder.append(
                IMUSample(
                    ts: 100.0 + Double(i) * (1.0 / 50.0),
                    pitch: 0.1, roll: 0.02, yaw: -0.05,
                    rx: 0.5, ry: -0.2, rz: 0.1,
                    gx: 0.0, gy: -1.0, gz: 0.0,
                    ax: 0.01, ay: 0.02, az: -0.01,
                    label: "weighted_pull_up",
                    setIndex: 2
                )
            )
        }

        let files = try XCTUnwrap(recorder.stopSession())
        XCTAssertEqual(files.sampleCount, 75)
        XCTAssertEqual(files.droppedSampleCount, 0)
        XCTAssertNil(files.writeErrorMessage)

        let csvLines = try String(contentsOf: files.csvURL, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(csvLines.count, 76)
        XCTAssertEqual(String(csvLines[0]), IMUSample.csvHeader)
        XCTAssertTrue(String(csvLines[1]).hasSuffix(",weighted_pull_up,2"))

        let jsonlLines = try String(contentsOf: files.jsonlURL, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(jsonlLines.count, 75)
        let firstSample = try JSONDecoder().decode(IMUSample.self, from: Data(jsonlLines[0].utf8))
        XCTAssertEqual(firstSample.label, "weighted_pull_up")
        XCTAssertEqual(firstSample.setIndex, 2)
    }
}

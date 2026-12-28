import XCTest
@testable import Jimmy

final class IMURecorderTests: XCTestCase {
    func testRecorderWritesExpectedCSVAndJSONLSchema() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("jimmy-imu-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let recorder = IMURecorder(directory: tmpDir)
        _ = try recorder.startSession(tag: "unit")

        let samples = HeadphoneMotionEngine.buildMockFrames(for: .singleNod, startTs: 10.0)
        for sample in samples {
            recorder.append(sample)
        }

        guard let files = recorder.stopSession() else {
            XCTFail("Expected IMURecordingFiles")
            return
        }

        XCTAssertEqual(files.sampleCount, samples.count)

        let csvText = try String(contentsOf: files.csvURL, encoding: .utf8)
        let csvLines = csvText.split(separator: "\n")
        XCTAssertEqual(String(csvLines[0]), "ts,pitch,roll,yaw,rx,ry,rz,gx,gy,gz,ax,ay,az,label")
        XCTAssertEqual(csvLines.count, samples.count + 1)

        let jsonlText = try String(contentsOf: files.jsonlURL, encoding: .utf8)
        let jsonlLines = jsonlText.split(separator: "\n")
        XCTAssertEqual(jsonlLines.count, samples.count)

        let decoded = try JSONDecoder().decode(IMUSample.self, from: Data(jsonlLines[0].utf8))
        XCTAssertEqual(decoded.label, "nod")
        XCTAssertEqual(decoded.ts, 10.0, accuracy: 0.0001)
    }
}

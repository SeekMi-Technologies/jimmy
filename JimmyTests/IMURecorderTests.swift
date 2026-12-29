import XCTest
@testable import Jimmy

final class IMURecorderTests: XCTestCase {
    func testRecorderWritesSetIndexAndPerSampleSensorLocation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy_imu_tests_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let recorder = IMURecorder(directory: tempDir)
        _ = try recorder.startSession(tag: "unit")

        let sources: [IMUSample.SensorLocation] = [.left, .right, .unknown]
        for i in 0..<75 {
            recorder.append(
                IMUSample(
                    ts: 100.0 + Double(i) * (1.0 / 50.0),
                    pitch: 0.1, roll: 0.02, yaw: -0.05,
                    rx: 0.5, ry: -0.2, rz: 0.1,
                    gx: 0.0, gy: -1.0, gz: 0.0,
                    ax: 0.01, ay: 0.02, az: -0.01,
                    label: "weighted_pull_up",
                    setIndex: 2,
                    sensorLocation: sources[i % sources.count]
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
        XCTAssertTrue(csvLines[0].hasSuffix(",set_index,sensor_location"))

        let jsonlLines = try String(contentsOf: files.jsonlURL, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(jsonlLines.count, 75)
        for (index, line) in jsonlLines.enumerated() {
            let source = sources[index % sources.count]
            XCTAssertTrue(csvLines[index + 1].hasSuffix(",weighted_pull_up,2,\(source.rawValue)"))
            let sample = try JSONDecoder().decode(IMUSample.self, from: Data(line.utf8))
            XCTAssertEqual(sample.label, "weighted_pull_up")
            XCTAssertEqual(sample.setIndex, 2)
            XCTAssertEqual(sample.sensorLocation, source)
        }
    }

    func testLegacySampleWithoutSensorLocation() throws {
        let line = """
        {"ts":1,"pitch":0,"roll":0,"yaw":0,"rx":0,"ry":0,"rz":0,"gx":0,"gy":-1,"gz":0,
         "ax":0,"ay":0,"az":0,"label":"rest","setIndex":0}
        """
        let sample = try JSONDecoder().decode(IMUSample.self, from: Data(line.utf8))
        XCTAssertNil(sample.sensorLocation)
        XCTAssertTrue(sample.csvRow.hasSuffix(",rest,0,unknown"))
    }
}

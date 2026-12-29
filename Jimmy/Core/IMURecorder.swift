import Foundation

public struct IMURecordingFiles: Sendable, Equatable {
    public let csvURL: URL
    public let jsonlURL: URL
    public let sampleCount: Int
    public let droppedSampleCount: Int
    public let writeErrorMessage: String?

    public init(
        csvURL: URL,
        jsonlURL: URL,
        sampleCount: Int,
        droppedSampleCount: Int = 0,
        writeErrorMessage: String? = nil
    ) {
        self.csvURL = csvURL
        self.jsonlURL = jsonlURL
        self.sampleCount = sampleCount
        self.droppedSampleCount = droppedSampleCount
        self.writeErrorMessage = writeErrorMessage
    }
}

/// Buffers 60Hz IMU samples and flushes them asynchronously to both CSV and JSONL local files.
public final class IMURecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.seekmi.jimmy.imuRecorder", qos: .utility)
    private let directory: URL
    private let encoder = JSONEncoder()

    private var csvHandle: FileHandle?
    private var jsonlHandle: FileHandle?
    private var currentCSVURL: URL?
    private var currentJSONLURL: URL?
    private var pendingCSV: [String] = []
    private var pendingJSONL: [String] = []
    private var writtenCSVCount: Int = 0
    private var droppedSampleCount: Int = 0
    private var lastWriteErrorMessage: String?
    private var isRecordingActive: Bool = false

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            self.directory = docs.appendingPathComponent("IMULogs", isDirectory: true)
        }
    }

    public func startSession(tag: String = "workout") throws -> (csvURL: URL, jsonlURL: URL) {
        try queue.sync {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            let stamp = formatter.string(from: Date())
            let uniqueSuffix = UUID().uuidString.prefix(8).lowercased()
            let base = "jimmy_\(tag)_\(stamp)_\(uniqueSuffix)"

            let csvURL = directory.appendingPathComponent("\(base).csv")
            let jsonlURL = directory.appendingPathComponent("\(base).jsonl")

            FileManager.default.createFile(atPath: csvURL.path, contents: Data((IMUSample.csvHeader + "\n").utf8))
            FileManager.default.createFile(atPath: jsonlURL.path, contents: Data())

            let cHandle = try FileHandle(forWritingTo: csvURL)
            try cHandle.seekToEnd()
            let jHandle = try FileHandle(forWritingTo: jsonlURL)
            try jHandle.seekToEnd()

            self.csvHandle = cHandle
            self.jsonlHandle = jHandle
            self.currentCSVURL = csvURL
            self.currentJSONLURL = jsonlURL
            self.pendingCSV.removeAll(keepingCapacity: true)
            self.pendingJSONL.removeAll(keepingCapacity: true)
            self.writtenCSVCount = 0
            self.droppedSampleCount = 0
            self.lastWriteErrorMessage = nil
            self.isRecordingActive = true

            return (csvURL, jsonlURL)
        }
    }

    public func append(_ sample: IMUSample) {
        queue.async { [weak self] in
            guard let self, self.isRecordingActive else { return }
            self.pendingCSV.append(sample.csvRow)
            if let data = try? self.encoder.encode(sample),
               let line = String(data: data, encoding: .utf8) {
                self.pendingJSONL.append(line)
            }
            if self.pendingCSV.count >= 60 {
                self.flushLocked()
            }
        }
    }

    public func stopSession() -> IMURecordingFiles? {
        queue.sync {
            guard isRecordingActive, let csvURL = currentCSVURL, let jsonlURL = currentJSONLURL else {
                return nil
            }
            flushLocked()
            try? csvHandle?.close()
            try? jsonlHandle?.close()
            csvHandle = nil
            jsonlHandle = nil
            isRecordingActive = false
            return IMURecordingFiles(
                csvURL: csvURL,
                jsonlURL: jsonlURL,
                sampleCount: writtenCSVCount,
                droppedSampleCount: droppedSampleCount,
                writeErrorMessage: lastWriteErrorMessage
            )
        }
    }

    public func currentSampleCount() -> Int {
        queue.sync { writtenCSVCount + pendingCSV.count }
    }

    private func flushLocked() {
        if !pendingCSV.isEmpty, let csvHandle {
            let count = pendingCSV.count
            let chunk = pendingCSV.joined(separator: "\n") + "\n"
            if let data = chunk.data(using: .utf8) {
                do {
                    try csvHandle.write(contentsOf: data)
                    writtenCSVCount += count
                } catch {
                    droppedSampleCount += count
                    lastWriteErrorMessage = error.localizedDescription
                }
            }
            pendingCSV.removeAll(keepingCapacity: true)
        }
        if !pendingJSONL.isEmpty, let jsonlHandle {
            let chunk = pendingJSONL.joined(separator: "\n") + "\n"
            if let data = chunk.data(using: .utf8) {
                do {
                    try jsonlHandle.write(contentsOf: data)
                } catch {
                    lastWriteErrorMessage = error.localizedDescription
                }
            }
            pendingJSONL.removeAll(keepingCapacity: true)
        }
    }
}

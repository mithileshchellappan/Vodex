import AVFoundation
import CoreMedia
import Foundation

final class AVCaptureAudioRecorder: NSObject, AudioCaptureService, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let fileManager: FileManager
    private let cacheDirectory: URL
    private let sessionQueue = DispatchQueue(label: "Vodex.Audio.Session")
    private let sampleQueue = DispatchQueue(label: "Vodex.Audio.Samples")
    private let stateLock = NSLock()
    private let logger = AppLogger.shared

    private var captureSession: AVCaptureSession?
    private var audioOutput: AVCaptureAudioDataOutput?
    private var currentInput: AVCaptureDeviceInput?
    private var activeAudioFile: AVAudioFile?
    private var activeAudioFormat: AVAudioFormat?
    private var rawCaptureURL: URL?
    private var fileWriteError: Error?
    private var recordedFrameCount: AVAudioFramePosition = 0
    private var liveAudioLevel: Float = 0

    private(set) var availableDevices: [AudioInputDevice] = []
    var recentAudioLevel: Float {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        return self.liveAudioLevel
    }

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.cacheDirectory = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("Caches")
            .appendingPathComponent("Vodex")
            .appendingPathComponent("Recordings")
        super.init()
        try? fileManager.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
        self.refreshDevices()
    }

    func refreshDevices() {
        let devices = Self.captureDevices()
            .map { AudioInputDevice(id: $0.uniqueID, name: $0.localizedName) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.availableDevices = devices
    }

    func startRecording(deviceID: String?) throws {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }

        self.fileWriteError = nil
        self.recordedFrameCount = 0
        self.liveAudioLevel = 0

        let rawURL = self.cacheDirectory.appendingPathComponent("capture-\(UUID().uuidString).caf")
        self.rawCaptureURL = rawURL

        try self.sessionQueue.sync {
            try self.configureSession(deviceID: deviceID, outputURL: rawURL)
        }
    }

    func stopRecording() async throws -> RecordedAudioClip {
        try await withCheckedThrowingContinuation { continuation in
            self.sessionQueue.async {
                do {
                    let clip = try self.finishRecordingLocked()
                    continuation.resume(returning: clip)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func cancelRecording() {
        self.sessionQueue.async {
            self.teardownSessionLocked()
            self.cleanupRawCapture()
            self.resetStateLocked()
        }
    }

    func cleanupStaleRecordings() {
        let expirationDate = Date().addingTimeInterval(-3600)
        guard let enumerator = self.fileManager.enumerator(at: self.cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }

        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modifiedAt = values.contentModificationDate,
                  modifiedAt < expirationDate
            else {
                continue
            }
            try? self.fileManager.removeItem(at: url)
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        _ = output
        _ = connection

        do {
            try self.appendSampleBuffer(sampleBuffer)
        } catch {
            self.stateLock.lock()
            self.fileWriteError = error
            self.stateLock.unlock()
        }
    }

    private static func captureDevices() -> [AVCaptureDevice] {
        let deviceTypes: [AVCaptureDevice.DeviceType] = if #available(macOS 14.0, *) {
            [.microphone, .external]
        } else {
            [.builtInMicrophone, .externalUnknown]
        }

        return AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .audio,
            position: .unspecified
        ).devices
    }

    private func configureSession(deviceID: String?, outputURL: URL) throws {
        self.teardownSessionLocked()

        guard let device = self.resolveDevice(deviceID: deviceID) else {
            throw SessionError.message("No microphone is available.")
        }

        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: self.sampleQueue)

        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        var committedConfiguration = false
        defer {
            if !committedConfiguration {
                session.commitConfiguration()
            }
        }

        guard session.canAddInput(input) else {
            throw SessionError.message("The selected microphone could not be attached.")
        }
        session.addInput(input)

        guard session.canAddOutput(output) else {
            throw SessionError.message("Audio capture output could not be attached.")
        }
        session.addOutput(output)

        self.captureSession = session
        self.audioOutput = output
        self.currentInput = input
        self.activeAudioFile = nil
        self.activeAudioFormat = nil
        self.rawCaptureURL = outputURL

        session.commitConfiguration()
        committedConfiguration = true

        session.startRunning()
        guard session.isRunning else {
            throw SessionError.message("Audio capture failed to start.")
        }

        self.logger.log(
            .info,
            category: "Audio",
            "Starting capture from microphone \(device.localizedName) [\(device.uniqueID)]"
        )
    }

    private func resolveDevice(deviceID: String?) -> AVCaptureDevice? {
        if let deviceID, !deviceID.isEmpty {
            return Self.captureDevices().first { $0.uniqueID == deviceID } ?? AVCaptureDevice.default(for: .audio)
        }
        return AVCaptureDevice.default(for: .audio) ?? Self.captureDevices().first
    }

    private func appendSampleBuffer(_ sampleBuffer: CMSampleBuffer) throws {
        guard let rawCaptureURL = self.rawCaptureURL else {
            throw SessionError.message("Capture destination is unavailable.")
        }

        if let error = self.readFileWriteError() {
            throw error
        }

        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            throw SessionError.message("Could not read microphone format information.")
        }
        let sampleFormat = AVAudioFormat(cmAudioFormatDescription: formatDescription)
        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0 else { return }

        let targetFormat: AVAudioFormat
        if let activeAudioFormat = self.activeAudioFormat {
            targetFormat = activeAudioFormat
        } else {
            let audioFile = try AVAudioFile(
                forWriting: rawCaptureURL,
                settings: sampleFormat.settings,
                commonFormat: sampleFormat.commonFormat,
                interleaved: sampleFormat.isInterleaved
            )
            self.activeAudioFile = audioFile
            self.activeAudioFormat = audioFile.processingFormat
            targetFormat = audioFile.processingFormat
        }

        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frameCount) else {
            throw SessionError.message("Failed to allocate a recording buffer.")
        }
        pcmBuffer.frameLength = frameCount

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList
        )
        guard status == noErr else {
            throw SessionError.message("Failed to copy audio data into the recording buffer.")
        }

        guard let activeAudioFile = self.activeAudioFile else {
            throw SessionError.message("Recording file was not initialized.")
        }

        try activeAudioFile.write(from: pcmBuffer)
        let measuredLevel = Self.measureLevel(of: pcmBuffer)
        self.stateLock.lock()
        self.recordedFrameCount += AVAudioFramePosition(frameCount)
        self.liveAudioLevel = max(measuredLevel, self.liveAudioLevel * 0.72)
        self.stateLock.unlock()
    }

    private func finishRecordingLocked() throws -> RecordedAudioClip {
        self.teardownSessionLocked()

        if let error = self.readFileWriteError() {
            self.cleanupRawCapture()
            self.resetStateLocked()
            throw error
        }

        guard let rawCaptureURL = self.rawCaptureURL else {
            throw SessionError.message("No recording was captured.")
        }

        let recordedFrameCount = self.recordedFrameCount
        guard recordedFrameCount > 0 else {
            self.cleanupRawCapture()
            self.resetStateLocked()
            throw SessionError.message("No audio was captured.")
        }

        let uploadURL = self.cacheDirectory.appendingPathComponent("upload-\(UUID().uuidString).wav")
        do {
            try Self.writePreferredAudioCopy(from: rawCaptureURL, to: uploadURL)

            let outputFile = try AVAudioFile(forReading: uploadURL)
            let duration = Double(outputFile.length) / outputFile.processingFormat.sampleRate
            let fileSize = ((try? self.fileManager.attributesOfItem(atPath: uploadURL.path)[.size]) as? NSNumber)?.intValue ?? 0
            let signal = try Self.measureSignal(of: uploadURL)

            self.logger.log(
                .info,
                category: "Audio",
                "Prepared clip duration=\(String(format: "%.3f", duration))s size=\(fileSize)B peak=\(String(format: "%.5f", signal.peak)) rms=\(String(format: "%.5f", signal.rms)) frames=\(outputFile.length)"
            )

            try? self.fileManager.removeItem(at: rawCaptureURL)
            self.resetStateLocked()

            guard duration >= 0.2, fileSize >= 1024 else {
                try? self.fileManager.removeItem(at: uploadURL)
                throw SessionError.message("The captured clip was too short to transcribe.")
            }

            return RecordedAudioClip(fileURL: uploadURL, duration: duration, frameCount: outputFile.length)
        } catch {
            try? self.fileManager.removeItem(at: uploadURL)
            try? self.fileManager.removeItem(at: rawCaptureURL)
            self.resetStateLocked()
            throw error
        }
    }

    private func cleanupRawCapture() {
        if let rawCaptureURL = self.rawCaptureURL {
            try? self.fileManager.removeItem(at: rawCaptureURL)
        }
    }

    private func teardownSessionLocked() {
        self.audioOutput?.setSampleBufferDelegate(nil, queue: nil)
        if let captureSession = self.captureSession, captureSession.isRunning {
            captureSession.stopRunning()
        }
        self.sampleQueue.sync {}
        self.captureSession = nil
        self.audioOutput = nil
        self.currentInput = nil
        self.activeAudioFile = nil
        self.activeAudioFormat = nil
    }

    private func resetStateLocked() {
        self.rawCaptureURL = nil
        self.recordedFrameCount = 0
        self.fileWriteError = nil
        self.liveAudioLevel = 0
    }

    private func readFileWriteError() -> Error? {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        return self.fileWriteError
    }

    private static func writePreferredAudioCopy(from sourceURL: URL, to outputURL: URL) throws {
        final class ConversionState: @unchecked Sendable {
            var reachedEnd = false
            var readError: Error?
        }

        let inputFile = try AVAudioFile(forReading: sourceURL)
        let inputFormat = inputFile.processingFormat
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ) else {
            throw SessionError.message("Could not create the normalized output format.")
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw SessionError.message("Could not create the audio converter.")
        }
        converter.sampleRateConverterQuality = AVAudioQuality.medium.rawValue

        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]

        let outputFile = try AVAudioFile(
            forWriting: outputURL,
            settings: outputSettings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )

        let inputCapacity: AVAudioFrameCount = 4096
        let outputCapacity = AVAudioFrameCount(
            ceil(Double(inputCapacity) * outputFormat.sampleRate / inputFormat.sampleRate)
        ) + 32

        let state = ConversionState()
        var conversionError: NSError?

        while true {
            guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity) else {
                throw SessionError.message("Could not allocate the normalized audio buffer.")
            }

            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if state.reachedEnd {
                    outStatus.pointee = .endOfStream
                    return nil
                }

                let remaining = inputFile.length - inputFile.framePosition
                guard remaining > 0 else {
                    state.reachedEnd = true
                    outStatus.pointee = .endOfStream
                    return nil
                }

                let framesToRead = AVAudioFrameCount(min(Int64(inputCapacity), remaining))
                guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: framesToRead) else {
                    state.readError = SessionError.message("Could not allocate the source audio buffer.")
                    outStatus.pointee = .noDataNow
                    return nil
                }

                do {
                    try inputFile.read(into: inputBuffer, frameCount: framesToRead)
                } catch {
                    state.readError = error
                    outStatus.pointee = .noDataNow
                    return nil
                }

                if inputBuffer.frameLength == 0 {
                    state.reachedEnd = true
                    outStatus.pointee = .endOfStream
                    return nil
                }

                outStatus.pointee = .haveData
                return inputBuffer
            }

            if let readError = state.readError {
                throw readError
            }
            if let conversionError {
                throw SessionError.message(conversionError.localizedDescription)
            }

            switch status {
            case .haveData:
                try outputFile.write(from: outputBuffer)
            case .inputRanDry:
                continue
            case .endOfStream:
                if outputBuffer.frameLength > 0 {
                    try outputFile.write(from: outputBuffer)
                }
                return
            case .error:
                throw SessionError.message("Audio conversion failed.")
            @unknown default:
                throw SessionError.message("Audio conversion finished in an unknown state.")
            }
        }
    }

    private static func measureLevel(of buffer: AVAudioPCMBuffer) -> Float {
        let audioBuffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        var sumSquares = 0.0
        var sampleCount = 0

        for audioBuffer in audioBuffers {
            guard let data = audioBuffer.mData else { continue }

            switch buffer.format.commonFormat {
            case .pcmFormatFloat32:
                let count = Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size
                let samples = data.bindMemory(to: Float.self, capacity: count)
                for index in 0 ..< count {
                    let sample = max(-1.0, min(1.0, samples[index]))
                    sumSquares += Double(sample * sample)
                }
                sampleCount += count
            case .pcmFormatInt16:
                let count = Int(audioBuffer.mDataByteSize) / MemoryLayout<Int16>.size
                let samples = data.bindMemory(to: Int16.self, capacity: count)
                for index in 0 ..< count {
                    let sample = Float(samples[index]) / Float(Int16.max)
                    sumSquares += Double(sample * sample)
                }
                sampleCount += count
            case .pcmFormatInt32:
                let count = Int(audioBuffer.mDataByteSize) / MemoryLayout<Int32>.size
                let samples = data.bindMemory(to: Int32.self, capacity: count)
                for index in 0 ..< count {
                    let sample = Float(samples[index]) / Float(Int32.max)
                    sumSquares += Double(sample * sample)
                }
                sampleCount += count
            default:
                continue
            }
        }

        guard sampleCount > 0 else { return 0 }

        let rms = sqrt(sumSquares / Double(sampleCount))
        let noiseFloor = 0.015
        let normalized = max(0, min(1, (rms - noiseFloor) / (1 - noiseFloor)))
        return Float(pow(normalized, 0.45))
    }

    private static func measureSignal(of fileURL: URL) throws -> AudioSignalSummary {
        let data = try Data(contentsOf: fileURL)
        guard data.count >= 44,
              data.starts(with: Data("RIFF".utf8)),
              data[8 ..< 12] == Data("WAVE".utf8)
        else {
            throw SessionError.message("Captured audio could not be analyzed.")
        }

        var offset = 12
        var peak: Float = 0
        var sumSquares: Double = 0
        var sampleCount = 0

        while offset + 8 <= data.count {
            let chunkID = data[offset ..< offset + 4]
            let chunkSize = Int(Self.readLittleEndianUInt32(from: data, at: offset + 4))
            let payloadStart = offset + 8
            let payloadEnd = min(payloadStart + chunkSize, data.count)

            if chunkID == Data("data".utf8) {
                var sampleOffset = payloadStart
                while sampleOffset + 1 < payloadEnd {
                    let sample = Int16(bitPattern: UInt16(Self.readLittleEndianUInt16(from: data, at: sampleOffset)))
                    let normalized = Float(sample) / Float(Int16.max)
                    peak = max(peak, abs(normalized))
                    sumSquares += Double(normalized * normalized)
                    sampleCount += 1
                    sampleOffset += 2
                }
                break
            }

            offset = payloadEnd + (chunkSize % 2)
        }

        guard sampleCount > 0 else {
            return AudioSignalSummary(peak: 0, rms: 0)
        }

        let rms = Float(sqrt(sumSquares / Double(sampleCount)))
        return AudioSignalSummary(peak: peak, rms: rms)
    }

    private static func readLittleEndianUInt16(from data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readLittleEndianUInt32(from data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

private struct AudioSignalSummary {
    let peak: Float
    let rms: Float
}

//
//  AudioConverter.swift
//  Power Core
//
//  Converts any user-imported audio file into the exact PCM format the
//  firmware expects: mono, 16-bit signed integer, 16kHz — matching
//  tools/wav_to_c.py's EXPECTED_RATE / EXPECTED_CHANNELS / EXPECTED_WIDTH
//  so the same clip could, in principle, be baked into firmware or sent
//  over BLE with no format drift between the two paths.
//

import Foundation
import AVFoundation

enum AudioConverterError: LocalizedError {
    case cannotOpenFile
    case cannotCreateConverter
    case conversionFailed(String)
    case clipTooLong(seconds: Double, limit: Double)

    var errorDescription: String? {
        switch self {
        case .cannotOpenFile:
            return "Couldn't open the selected audio file."
        case .cannotCreateConverter:
            return "Couldn't set up audio conversion for this file."
        case .conversionFailed(let reason):
            return "Audio conversion failed: \(reason)"
        case .clipTooLong(let seconds, let limit):
            return String(format: "Clip is %.1fs long — sounds must be under %.0fs to fit on-device flash.", seconds, limit)
        }
    }
}

enum AudioConverter {

    /// Flash budget guardrail. The XIAO Sense's external QSPI flash is 2MB
    /// shared across firmware + all custom slots — keep this conservative
    /// until the real per-slot budget is known from the firmware side.
    static let maxClipSeconds: Double = 6.0

    /// Converts `sourceURL` to raw little-endian Int16 PCM `Data` at the
    /// firmware's required format. This is the same `Data` shape the
    /// BLE audio-chunk characteristic expects — no additional framing.
    static func convertToDeviceFormat(sourceURL: URL) async throws -> Data {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration).seconds
        guard duration <= maxClipSeconds else {
            throw AudioConverterError.clipTooLong(seconds: duration, limit: maxClipSeconds)
        }

        guard let file = try? AVAudioFile(forReading: sourceURL) else {
            throw AudioConverterError.cannotOpenFile
        }

        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: PowerCoreBLE.AudioFormat.sampleRate,
            channels: PowerCoreBLE.AudioFormat.channels,
            interleaved: true
        )!

        guard let converter = AVAudioConverter(from: file.processingFormat, to: targetFormat) else {
            throw AudioConverterError.cannotCreateConverter
        }

        let sourceFrameCount = AVAudioFrameCount(file.length)
        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: sourceFrameCount) else {
            throw AudioConverterError.cannotOpenFile
        }
        try file.read(into: sourceBuffer)

        let ratio = PowerCoreBLE.AudioFormat.sampleRate / file.processingFormat.sampleRate
        let outputFrameCapacity = AVAudioFrameCount(Double(sourceFrameCount) * ratio) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCapacity) else {
            throw AudioConverterError.cannotOpenFile
        }

        var error: NSError?
        var suppliedSource = false
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if suppliedSource {
                outStatus.pointee = .endOfStream
                return nil
            }
            suppliedSource = true
            outStatus.pointee = .haveData
            return sourceBuffer
        }

        guard status != .error else {
            throw AudioConverterError.conversionFailed(error?.localizedDescription ?? "unknown converter error")
        }

        return pcmData(from: outputBuffer)
    }

    /// Extracts raw Int16 sample bytes from a converted buffer.
    private static func pcmData(from buffer: AVAudioPCMBuffer) -> Data {
        guard let channelData = buffer.int16ChannelData else { return Data() }
        let frameLength = Int(buffer.frameLength)
        let samples = channelData[0]
        return Data(bytes: samples, count: frameLength * MemoryLayout<Int16>.size)
    }
}

import AppKit
import Foundation

/// Plays authentic LoL Smart Ping WAV audio bundled in `Contents/Resources/Sounds/`
/// (with optional user override in `~/Library/Application Support/AgentPingWheel/sounds/` and synthesized fallback).
@MainActor
final class PingSoundPlayer {
    private var cache: [String: Data] = [:]
    private var activeSounds: [NSSound] = []
    private var pendingEchoWorkItems: [DispatchWorkItem] = []

    init() {
        // Preload bundled WAVs for zero-latency playback
        for key in ["danger", "omw", "assist", "missing", "tick"] {
            if let data = Self.loadAudioData(for: key) {
                cache[key] = data
            }
        }
    }

    func playPing(for direction: WheelDirection, iconName: String, escalationLevel: Int = 1) {
        let key: String
        switch iconName {
        case LoLIconID.missing: key = "missing"
        case LoLIconID.danger: key = "danger"
        case LoLIconID.onMyWay: key = "omw"
        case LoLIconID.assist: key = "assist"
        default:
            switch direction {
            case .left: key = "missing"
            case .top: key = "danger"
            case .right: key = "omw"
            case .bottom: key = "assist"
            }
        }

        // Cancel any pending echoes from a previous ping before starting a new burst
        cancelPendingEchoes()

        // Polyphonic overlapping rapid-fire cascades matching LoL Smart Ping barrages
        switch escalationLevel {
        case 3...:
            // Lv.3 MAX: 4-shot rapid-fire overlapping barrage
            play(key: key, volume: 0.78)
            scheduleEcho(key: key, delay: 0.085, volume: 0.70)
            scheduleEcho(key: key, delay: 0.165, volume: 0.64)
            scheduleEcho(key: key, delay: 0.250, volume: 0.55)
        case 2:
            // Lv.2: 2 rich overlapping pings
            play(key: key, volume: 0.70)
            scheduleEcho(key: key, delay: 0.125, volume: 0.62)
        default:
            // Lv.1: single crisp ping
            play(key: key, volume: 0.58)
        }
    }

    private func cancelPendingEchoes() {
        for item in pendingEchoWorkItems {
            item.cancel()
        }
        pendingEchoWorkItems.removeAll()
    }

    private func scheduleEcho(key: String, delay: TimeInterval, volume: Float) {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.play(key: key, volume: volume)
            }
        }
        pendingEchoWorkItems.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func playSectorTick() {
        play(key: "tick", volume: 0.25)
    }

    private func play(key: String, volume: Float) {
        let data: Data
        if let cached = cache[key] {
            data = cached
        } else if let loaded = Self.loadAudioData(for: key) {
            cache[key] = loaded
            data = loaded
        } else {
            let fallback = Self.synthesizeFallbackWAV(for: key)
            cache[key] = fallback
            data = fallback
        }

        if let sound = NSSound(data: data) {
            sound.volume = volume
            activeSounds.removeAll(where: { !$0.isPlaying })
            activeSounds.append(sound)
            sound.play()
        }
    }

    private static func loadAudioData(for key: String) -> Data? {
        let fm = FileManager.default
        let extensions = ["wav", "mp3", "m4a", "aiff"]

        // 1. User override directory: ~/Library/Application Support/AgentPingWheel/sounds/
        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let userSounds = appSupport.appendingPathComponent("AgentPingWheel/sounds", isDirectory: true)
            for ext in extensions {
                let candidate = userSounds.appendingPathComponent("\(key).\(ext)")
                if let data = try? Data(contentsOf: candidate) {
                    return data
                }
            }
        }

        // 2. Bundled app resources: AgentPingWheel.app/Contents/Resources/Sounds/
        if let resURL = Bundle.main.resourceURL {
            let bundledSounds = resURL.appendingPathComponent("Sounds", isDirectory: true)
            for ext in extensions {
                let candidate = bundledSounds.appendingPathComponent("\(key).\(ext)")
                if let data = try? Data(contentsOf: candidate) {
                    return data
                }
            }
        }

        return nil
    }

    // MARK: - Minimal Fallback Synth (only if bundled WAVs are missing)

    private static func synthesizeFallbackWAV(for key: String) -> Data {
        let sampleRate = 44_100
        let duration = key == "tick" ? 0.03 : 0.20
        let frameCount = Int(Double(sampleRate) * duration)
        var samples = [Int16](repeating: 0, count: frameCount)
        let freq: Double = key == "tick" ? 1320 : 880

        for i in 0..<frameCount {
            let t = Double(i) / Double(sampleRate)
            let env = exp(-t * 24.0)
            let v = max(-1.0, min(1.0, sin(2 * .pi * freq * t) * env * 0.5))
            samples[i] = Int16(v * 32_767.0)
        }

        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(&data, chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(&data, UInt32(16))
        appendLE(&data, UInt16(1))
        appendLE(&data, numChannels)
        appendLE(&data, UInt32(sampleRate))
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(&data, dataSize)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

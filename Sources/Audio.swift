import Cocoa
import AVFoundation
import CoreAudio

struct AudioInputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String

    static func list() -> [AudioInputDevice] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { dev in
            var streamAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                        mScope: kAudioObjectPropertyScopeInput,
                                                        mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(dev, &streamAddr, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            func strProp(_ sel: AudioObjectPropertySelector) -> String? {
                var pAddr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                var ref: Unmanaged<CFString>?
                var pSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                guard AudioObjectGetPropertyData(dev, &pAddr, 0, nil, &pSize, &ref) == noErr, let cf = ref?.takeRetainedValue() else { return nil }
                return cf as String
            }
            guard let uid = strProp(kAudioDevicePropertyDeviceUID), let name = strProp(kAudioDevicePropertyDeviceNameCFString) else { return nil }
            return AudioInputDevice(id: dev, uid: uid, name: name)
        }
    }
}

enum SystemAudio {
    private static var previousMute: UInt32? = nil

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr, dev != 0 else { return nil }
        return dev
    }

    static func muteForDictation() {
        guard Config.muteOnDictate, let dev = defaultOutputDevice() else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                              mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(dev, &addr) else { return }
        var val: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &val) == noErr {
            previousMute = val
            if val == 0 {
                var mute: UInt32 = 1
                AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &mute)
            }
        }
    }

    static func restoreAfterDictation() {
        guard let prev = previousMute, let dev = defaultOutputDevice() else { previousMute = nil; return }
        previousMute = nil
        if prev == 0 {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                  mScope: kAudioDevicePropertyScopeOutput,
                                                  mElement: kAudioObjectPropertyElementMain)
            var unmute: UInt32 = 0
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &unmute)
        }
    }
}


// MARK: - Recorder (16 kHz mono PCM16 WAV)

final class Recorder {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var pcm = Data()
    private let lock = NSLock()
    private(set) var recording = false
    var onLevel: ((Float) -> Void)?
    var onChunk: ((Data) -> Void)?
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

    func start() throws {
        lock.withLock { pcm = Data() }
        let input = engine.inputNode
        let uid = Config.micUID
        if !uid.isEmpty, let dev = AudioInputDevice.list().first(where: { $0.uid == uid }) {
            try? input.auAudioUnit.setDeviceID(dev.id)
        }
        let fmt = input.outputFormat(forBus: 0)
        converter = AVAudioConverter(from: fmt, to: target)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in
            guard let self, let conv = self.converter else { return }
            let ratio = 16000.0 / fmt.sampleRate
            let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: self.target, frameCapacity: cap) else { return }
            var supplied = false
            var err: NSError?
            conv.convert(to: out, error: &err) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true; status.pointee = .haveData; return buf
            }
            guard err == nil, let ch = out.int16ChannelData else { return }
            let n = Int(out.frameLength)
            var peak: Int16 = 0
            for k in 0..<n { peak = max(peak, abs(ch[0][k] == Int16.min ? Int16.max : ch[0][k])) }
            self.onLevel?(Float(peak) / 32767)
            let chunk = Data(bytes: ch[0], count: n * 2)
            self.lock.withLock { self.pcm.append(chunk) }
            self.onChunk?(chunk)
        }
        engine.prepare()
        try engine.start()
        recording = true
    }

    /// Returns WAV data and duration in seconds.
    func stop() -> (wav: Data, seconds: Double) {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        recording = false
        let d = lock.withLock { pcm }
        return (Recorder.wav(pcm16: d), Double(d.count) / 2 / 16000)
    }

    static func wav(pcm16: Data, rate: UInt32 = 16000) -> Data {
        var h = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; h.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; h.append(Data(bytes: &x, count: 2)) }
        h.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm16.count))
        h.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        h.append("data".data(using: .ascii)!); u32(UInt32(pcm16.count))
        return h + pcm16
    }
}


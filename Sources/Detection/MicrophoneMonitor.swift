import CoreAudio
import Foundation

/// Reads audio-input activity *metadata* only (which processes are running input).
/// No audio samples are ever read and no microphone permission is required.
enum MicrophoneMonitor {
    static func read() -> MicReading {
        switch microphoneActive() {
        case .some(true): return .active
        case .some(false): return .idle
        case .none: return .unavailable
        }
    }
}

// Preserved unchanged from MicPause 1.0: returns true if any audio process is running
// input, false if none is, nil if Core Audio could not say.
func microphoneActive() -> Bool? {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
    if size == 0 { return false }
    let stride = MemoryLayout<AudioObjectID>.stride
    guard Int(size) >= stride, Int(size) % stride == 0 else { return nil }
    var objects = [AudioObjectID](repeating: 0, count: Int(size) / stride)
    let result = objects.withUnsafeMutableBytes { bytes in
        AudioObjectGetPropertyData(system, &address, 0, nil, &size, bytes.baseAddress!)
    }
    guard result == noErr, Int(size) <= objects.count * stride, Int(size) % stride == 0 else { return nil }
    var unknown = false
    for object in objects.prefix(Int(size) / stride) {
        var input = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningInput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var running: UInt32 = 0
        var length = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &input, 0, nil, &length, &running)
        if status == noErr {
            if running != 0 { return true }
        } else { unknown = true }
    }
    return unknown ? nil : false
}

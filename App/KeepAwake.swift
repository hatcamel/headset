import AVFoundation
import CoreAudio

/// Plays an inaudible tone to the headset, so that it does not turn itself off.
final class KeepAwake {
    private var engine: AVAudioEngine?

    /// Starts or stops the tone. `device` is the audio device name of the headset.
    func update(on: Bool, device: String?) throws {
        guard on, let device, let id = Self.outputDevice(where: { Self.name(of: $0) == device }) else {
            engine?.stop()
            engine = nil
            return
        }
        // The engine stops by itself when the dongle is disconnected.
        if engine?.isRunning == true { return }

        let engine = AVAudioEngine()
        var deviceID = id
        guard let unit = engine.outputNode.audioUnit else { return }
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }

        // One second of 20 Hz at -60 dB. This is far below the limit of hearing.
        let rate = 48_000.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)),
              let channels = buffer.floatChannelData else { return }
        buffer.frameLength = buffer.frameCapacity
        for frame in 0..<Int(rate) {
            let value = Float(0.001 * sin(2 * .pi * 20 * Double(frame) / rate))
            channels[0][frame] = value
            channels[1][frame] = value
        }

        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
        self.engine = engine
    }

    /// Moves the sound of the Mac from the headset to the built-in speakers, or back.
    /// Returns false if the sound was at a different output, or if macOS refuses.
    static func moveSound(toHeadset: Bool, device: String?) -> Bool {
        guard let headset = outputDevice(where: { name(of: $0) == device }),
              let speakers = outputDevice(where: isBuiltIn) else { return false }
        var target = toHeadset ? headset : speakers
        var current = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &current) == noErr,
              current == (toHeadset ? speakers : headset) else { return false }
        return AudioObjectSetPropertyData(system, &address, 0, nil, size, &target) == noErr
    }

    private static func isBuiltIn(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type) == noErr
            && type == kAudioDeviceTransportTypeBuiltIn
    }

    private static func outputDevice(where matches: (AudioDeviceID) -> Bool) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { hasOutput($0) && matches($0) }
    }

    private static func name(of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }
}

import Foundation
import Combine
import CoreAudio
import AudioToolbox

// How it works:
// 1. Create a process tap of all system audio except this app, with
//    mutedWhenTapped: while the tap is being read, macOS mutes the original
//    output.
// 2. Create a hidden aggregate device: input is the tap, output is the
//    current speakers or headphones.
// 3. On the audio thread, apply gain, optional compression and a peak
//    limiter, then send the result to the output.
// The tap and the aggregate device are private to this process. The app
// removes them on quit, and they don't outlive the process.

/// Parameters written by the UI and read on the audio thread.
final class DSPParams: @unchecked Sendable {
    var gain: Float = 2
    var compress = false
}

/// Signal processing. Runs on the audio thread and never allocates.
final class DSPState: @unchecked Sendable {
    private var gainCoef: Float = 0.001
    private var compAttack: Float = 0.004
    private var compRelease: Float = 0.0001
    private var compSmooth: Float = 0.002
    private var limRelease: Float = 0.0002

    private var smoothedGain: Float = 1
    private var compEnv: Float = 0
    private var compGain: Float = 1
    private var limGain: Float = 1

    // Compressor: −30 dB threshold, 4:1, +12 dB makeup for quiet sounds
    private let threshold: Float = -30
    private let ratio: Float = 4
    private let makeup: Float = 12
    // Limiter: ceiling at about −1 dBFS
    private let ceiling: Float = 0.89

    func setSampleRate(_ sampleRate: Float) {
        let sr = sampleRate > 0 ? sampleRate : 48_000
        func coef(_ seconds: Float) -> Float { 1 - expf(-1 / (seconds * sr)) }
        gainCoef = coef(0.03)
        compAttack = coef(0.005)
        compRelease = coef(0.25)
        compSmooth = coef(0.01)
        limRelease = coef(0.15)
    }

    func render(input: UnsafeMutableAudioBufferListPointer,
                tapChannels: Int,
                output: UnsafeMutableAudioBufferListPointer,
                params: DSPParams) {
        // Start with silence on every output channel
        for buffer in output {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard input.count > 0, output.count > 0 else { return }

        // --- Source: the tap is the last input buffer(s) ---
        let last = input[input.count - 1]
        guard let lastData = last.mData else { return }
        let lastChannels = max(Int(last.mNumberChannels), 1)
        var inL = lastData.assumingMemoryBound(to: Float.self)
        var inR = inL
        var inStride = lastChannels
        var inFrames = Int(last.mDataByteSize) / (4 * lastChannels)

        if lastChannels >= 2 {
            inR = inL + 1
        } else if tapChannels >= 2, input.count >= 2 {
            let prev = input[input.count - 2]
            if prev.mNumberChannels == 1, let prevData = prev.mData {
                inL = prevData.assumingMemoryBound(to: Float.self)
                inStride = 1
                inFrames = min(inFrames, Int(prev.mDataByteSize) / 4)
            }
        }

        // --- Destination: the first two channels of the output device ---
        guard let out0 = output[0].mData else { return }
        let out0Channels = max(Int(output[0].mNumberChannels), 1)
        let outL = out0.assumingMemoryBound(to: Float.self)
        var outR: UnsafeMutablePointer<Float>? = nil
        var outRStride = out0Channels
        var outFrames = Int(output[0].mDataByteSize) / (4 * out0Channels)

        if out0Channels >= 2 {
            outR = outL + 1
        } else if output.count >= 2, let out1 = output[1].mData {
            let ch = max(Int(output[1].mNumberChannels), 1)
            outR = out1.assumingMemoryBound(to: Float.self)
            outRStride = ch
            outFrames = min(outFrames, Int(output[1].mDataByteSize) / (4 * ch))
        }

        let frames = min(inFrames, outFrames)
        guard frames > 0 else { return }

        let targetGain = params.gain
        let useComp = params.compress

        for i in 0..<frames {
            var l = inL[i * inStride]
            var r = inR[i * inStride]

            smoothedGain += (targetGain - smoothedGain) * gainCoef

            var targetComp: Float = 1
            if useComp {
                let peak = max(abs(l), abs(r))
                compEnv += (peak - compEnv) * (peak > compEnv ? compAttack : compRelease)
                let envDb = 20 * log10f(max(compEnv, 1e-6))
                let over = envDb - threshold
                let reduction: Float = over > 0 ? over * (1 - 1 / ratio) : 0
                targetComp = powf(10, (makeup - reduction) / 20)
            }
            compGain += (targetComp - compGain) * compSmooth

            let g = smoothedGain * compGain
            l *= g
            r *= g

            // Limiter: clamps peaks instantly, releases smoothly
            let p = max(abs(l), abs(r))
            if p * limGain > ceiling {
                limGain = ceiling / p
            } else {
                limGain += (1 - limGain) * limRelease
            }
            l = min(max(l * limGain, -1), 1)
            r = min(max(r * limGain, -1), 1)

            if let outR = outR {
                outL[i * out0Channels] = l
                outR[i * outRStride] = r
            } else {
                outL[i * out0Channels] = 0.5 * (l + r)
            }
        }
    }
}

struct AudioError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class AudioEngine: ObservableObject {
    @Published var percent: Double {
        didSet {
            params.gain = Float(percent / 100)
            UserDefaults.standard.set(percent, forKey: "percent")
        }
    }
    @Published var compress: Bool {
        didSet {
            params.compress = compress
            UserDefaults.standard.set(compress, forKey: "compress")
        }
    }
    @Published private(set) var status = Strings.starting
    @Published private(set) var isRunning = false

    private let params = DSPParams()
    private let dsp = DSPState()
    // On macOS 26 and later an IOProc without its own queue silently never runs
    private let ioQueue = DispatchQueue(label: "local.volumeboost.io", qos: .userInteractive)
    private let unknownID = AudioObjectID(kAudioObjectUnknown)
    private let systemObject = AudioObjectID(kAudioObjectSystemObject)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var didStart = false
    private var restartWork: DispatchWorkItem?

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "percent") as? Double ?? 200
        percent = min(max(saved, 100), 600)
        compress = defaults.bool(forKey: "compress")
        params.gain = Float(percent / 100)
        params.compress = compress
    }

    // MARK: - Control

    func startIfNeeded() {
        guard !didStart else { return }
        didStart = true
        installDeviceListener()
        start()
    }

    func shutdown() {
        stopAudio()
        isRunning = false
    }

    private func start() {
        stopAudio()
        do {
            let outputID = try defaultOutputDevice()
            let outputUID = try stringProperty(outputID, kAudioDevicePropertyDeviceUID)
            let outputName = (try? stringProperty(outputID, kAudioObjectPropertyName))
                ?? Strings.outputDeviceFallback
            let ownProcess = try ownProcessObject(outputID: outputID)

            // 1. Tap all audio except our own
            let tap = CATapDescription(stereoGlobalTapButExcludeProcesses: [ownProcess])
            tap.uuid = UUID()
            tap.name = "Volume Boost"
            tap.isPrivate = true
            tap.muteBehavior = .mutedWhenTapped

            var newTap = unknownID
            try check(AudioHardwareCreateProcessTap(tap, &newTap), Strings.errCapture)
            tapID = newTap

            var format = AudioStreamBasicDescription()
            try getProperty(newTap, kAudioTapPropertyFormat, &format)

            // 2. Hidden aggregate device: tap → speakers
            let description: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Volume Boost",
                kAudioAggregateDeviceUIDKey: "local.volumeboost.aggregate." + UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [
                    [kAudioSubDeviceUIDKey: outputUID]
                ],
                kAudioAggregateDeviceTapListKey: [
                    [kAudioSubTapDriftCompensationKey: true,
                     kAudioSubTapUIDKey: tap.uuid.uuidString]
                ],
            ]
            var newAggregate = unknownID
            try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &newAggregate),
                      Strings.errCreateDevice)
            aggregateID = newAggregate

            var sampleRate = Float64(0)
            if (try? getProperty(newAggregate, kAudioDevicePropertyNominalSampleRate, &sampleRate)) == nil {
                sampleRate = format.mSampleRate
            }
            dsp.setSampleRate(Float(sampleRate))

            // 3. Audio processing
            var newProc: AudioDeviceIOProcID?
            let block = AudioEngine.makeIOBlock(dsp: dsp, params: params,
                                                tapChannels: Int(format.mChannelsPerFrame))
            try check(AudioDeviceCreateIOProcIDWithBlock(&newProc, newAggregate, ioQueue, block),
                      Strings.errConnect)
            procID = newProc
            try check(AudioDeviceStart(newAggregate, newProc), Strings.errStart)

            isRunning = true
            status = Strings.running(outputName)
        } catch {
            stopAudio()
            isRunning = false
            status = error.localizedDescription
        }
    }

    private func stopAudio() {
        if aggregateID != unknownID {
            if let procID = procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != unknownID {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = unknownID
        tapID = unknownID
    }

    private static func makeIOBlock(dsp: DSPState, params: DSPParams, tapChannels: Int) -> AudioDeviceIOBlock {
        return { _, inputData, _, outputData, _ in
            let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            let output = UnsafeMutableAudioBufferListPointer(outputData)
            dsp.render(input: input, tapChannels: tapChannels, output: output, params: params)
        }
    }

    // Headphones plugged in or output device changed — restart on the new device
    private func installDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(systemObject, &address, DispatchQueue.main) { [weak self] _, _ in
            self?.scheduleRestart()
        }
    }

    private func scheduleRestart() {
        restartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.start() }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: - Core Audio properties

    private func check(_ status: OSStatus, _ message: String) throws {
        guard status == noErr else {
            throw AudioError(message: "\(message) (\(Strings.errorCode) \(status))")
        }
    }

    private func getProperty<T>(_ object: AudioObjectID,
                                _ selector: AudioObjectPropertySelector,
                                _ value: inout T) throws {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size,
                                       UnsafeMutableRawPointer(pointer))
        }
        try check(status, Strings.errReadSettings)
    }

    private func stringProperty(_ object: AudioObjectID,
                                _ selector: AudioObjectPropertySelector) throws -> String {
        var value: Unmanaged<CFString>? = nil
        try getProperty(object, selector, &value)
        guard let string = value?.takeRetainedValue() else {
            throw AudioError(message: Strings.errDeviceName)
        }
        return string as String
    }

    private func defaultOutputDevice() throws -> AudioDeviceID {
        var device = unknownID
        try getProperty(systemObject, kAudioHardwarePropertyDefaultOutputDevice, &device)
        guard device != unknownID else { throw AudioError(message: Strings.errNoOutput) }
        return device
    }

    /// This process's audio object, so the tap doesn't capture our own output.
    /// Core Audio creates it only after the process has played audio at least
    /// once, so if needed we briefly play silence.
    private func ownProcessObject(outputID: AudioDeviceID) throws -> AudioObjectID {
        if let object = translateOwnPID() { return object }

        let silence: AudioDeviceIOBlock = { _, _, _, outputData, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(outputData) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
        }
        var warmProc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&warmProc, outputID, ioQueue, silence),
                  Strings.errPrepareOutput)
        guard let proc = warmProc else {
            throw AudioError(message: Strings.errPrepareOutput)
        }
        defer {
            AudioDeviceStop(outputID, proc)
            AudioDeviceDestroyIOProcID(outputID, proc)
        }
        AudioDeviceStart(outputID, proc)

        for _ in 0..<30 {
            if let object = translateOwnPID() { return object }
            usleep(50_000)
        }
        throw AudioError(message: Strings.errOwnProcess)
    }

    private func translateOwnPID() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var pid = getpid()
        var object = unknownID
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(systemObject, &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid,
                                                &size, &object)
        return (status == noErr && object != unknownID) ? object : nil
    }
}

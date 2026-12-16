import ScreenCaptureKit
import AudioToolbox
//
//  AudioDeviceManager.swift
//  MacInfo
//
//  Created by iTGemini on 10.12.2026.
//

import Combine
import Foundation
import CoreAudio
@preconcurrency import AVFoundation

final class AtomicLevelContainer: @unchecked Sendable {
    private let recLock = NSLock()
    private var _recordingFile: AVAudioFile?
    private var _pendingRecordingURL: URL?
    private var _recordingSampleRate: Double = 32_000

    func beginRecording(to url: URL, sampleRate: Double) {
        recLock.lock()
        _recordingFile = nil
        _pendingRecordingURL = url
        _recordingSampleRate = sampleRate > 0 ? sampleRate : 32_000
        recLock.unlock()
    }

    func endRecording() -> URL? {
        recLock.lock()
        let url = _pendingRecordingURL
        _recordingFile = nil
        _pendingRecordingURL = nil
        recLock.unlock()
        return url
    }

    func appendInputBuffer(_ inputData: UnsafePointer<AudioBufferList>) {
        recLock.lock()
        defer { recLock.unlock() }
        guard let url = _pendingRecordingURL else { return }

        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard let first = abl.first, let firstData = first.mData, first.mDataByteSize >= 4 else { return }

        let bufferCount = abl.count
        let interleavedChannels = max(1, Int(first.mNumberChannels))
        let totalChannels = bufferCount > 1 ? bufferCount : interleavedChannels
        let bytesPerSample = MemoryLayout<Float32>.size
        let frameCount = Int(first.mDataByteSize) / (bytesPerSample * (bufferCount > 1 ? 1 : interleavedChannels))
        guard frameCount > 0 else { return }

        guard let pcmFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: _recordingSampleRate,
            channels: AVAudioChannelCount(totalChannels),
            interleaved: false
        ) else { return }

        if _recordingFile == nil {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: pcmFormat.sampleRate,
                AVNumberOfChannelsKey: totalChannels,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: true
            ]
            _recordingFile = try? AVAudioFile(
                forWriting: url,
                settings: settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
        }

        guard let file = _recordingFile,
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(frameCount)),
              let dstChannels = pcmBuffer.floatChannelData else { return }
        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)

        if bufferCount > 1 {
            for ch in 0..<totalChannels {
                guard let src = abl[ch].mData?.assumingMemoryBound(to: Float32.self) else { continue }
                let copyFrames = min(frameCount, Int(abl[ch].mDataByteSize) / bytesPerSample)
                dstChannels[ch].update(from: src, count: copyFrames)
            }
        } else {
            let src = firstData.assumingMemoryBound(to: Float32.self)
            for frame in 0..<frameCount {
                for ch in 0..<totalChannels {
                    dstChannels[ch][frame] = src[frame * totalChannels + ch]
                }
            }
        }

        try? file.write(from: pcmBuffer)
    }

    private let lock = NSLock()
    private var _value: Float = 0.0
    private var _isInputActive: Bool = false
    private var lastUpdateTime: CFAbsoluteTime = 0.0
    
    var value: Float {
        get {
            lock.lock(); defer { lock.unlock() }
            return _value
        }
        set {
            lock.lock(); defer { lock.unlock() }
            _value = newValue
        }
    }
    
    var isInputActive: Bool {
        get {
            lock.lock(); defer { lock.unlock() }
            return _isInputActive
        }
        set {
            lock.lock(); defer { lock.unlock() }
            _isInputActive = newValue
        }
    }
    
    func shouldThrottle() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let currentTime = CFAbsoluteTimeGetCurrent()
        if currentTime - lastUpdateTime >= 0.033 {
            lastUpdateTime = currentTime
            return false
        }
        return true
    }
}

// MARK: - Global Audio Callback (C-API)

private func audioDeviceIOCallback(
    inDevice: AudioObjectID,
    inNow: UnsafePointer<AudioTimeStamp>,
    inInputData: UnsafePointer<AudioBufferList>,
    inInputTime: UnsafePointer<AudioTimeStamp>,
    outOutputData: UnsafeMutablePointer<AudioBufferList>,
    outOutputTime: UnsafePointer<AudioTimeStamp>,
    inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let clientData = inClientData else { return noErr }
    
    let manager = Unmanaged<AudioDeviceManager>.fromOpaque(clientData).takeUnretainedValue()
    
    guard manager.sharedLevelContainer.isInputActive else { return noErr }
    
    let numBuffers = Int(inInputData.pointee.mNumberBuffers)
    guard numBuffers > 0 else { return noErr }
    
    var maxPeak: Float = 0.0
    
    var streamDesc = AudioStreamBasicDescription()
    var descSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    var descAddr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamFormat,
        mScope: kAudioDevicePropertyScopeInput,
        mElement: kAudioObjectPropertyElementMain
    )
    let hasDesc = AudioObjectGetPropertyData(inDevice, &descAddr, 0, nil, &descSize, &streamDesc) == noErr
    let isFloat = hasDesc ? ((streamDesc.mFormatFlags & kAudioFormatFlagIsFloat) != 0) : true
    let bitsPerChannel = hasDesc ? Int(streamDesc.mBitsPerChannel) : 32

    let bufferList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    for buffer in bufferList {
        guard let mData = buffer.mData else { continue }
        let byteSize = Int(buffer.mDataByteSize)
        guard byteSize > 0 else { continue }

        if isFloat && bitsPerChannel == 32 {
            let count = min(byteSize / MemoryLayout<Float32>.size, 512)
            let samples = mData.assumingMemoryBound(to: Float32.self)
            for j in 0..<count {
                let s = abs(samples[j])
                if !s.isNaN && !s.isInfinite && s > maxPeak { maxPeak = s }
            }
        } else if !isFloat && bitsPerChannel == 16 {
            let count = min(byteSize / MemoryLayout<Int16>.size, 512)
            let samples = mData.assumingMemoryBound(to: Int16.self)
            for j in 0..<count {
                let s = Float(abs(Int32(samples[j]))) / 32768.0
                if s > maxPeak { maxPeak = s }
            }
        } else if !isFloat && bitsPerChannel == 24 {
            let bytes = mData.assumingMemoryBound(to: UInt8.self)
            let count = min(byteSize / 3, 512)
            for j in 0..<count {
                let offset = j * 3
                let raw = (Int32(Int8(bitPattern: bytes[offset + 2])) << 16)
                    | (Int32(bytes[offset + 1]) << 8)
                    | Int32(bytes[offset])
                let s = Float(abs(raw)) / 8388608.0
                if s > maxPeak { maxPeak = s }
            }
        } else {
            let count = min(byteSize / MemoryLayout<Int32>.size, 512)
            let samples = mData.assumingMemoryBound(to: Int32.self)
            for j in 0..<count {
                let s = Float(abs(Int64(samples[j]))) / 2147483648.0
                if s > maxPeak { maxPeak = s }
            }
        }
    }
    
    manager.sharedLevelContainer.appendInputBuffer(inInputData)
    manager.sharedLevelContainer.value = maxPeak
    
    if !manager.sharedLevelContainer.shouldThrottle() {
        DispatchQueue.main.async { [weak manager] in
            guard let manager = manager else { return }
            manager.inputLevel = maxPeak
        }
    }
    
    return noErr
}

// MARK: - Audio Device Model

struct AudioDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let name: String
    let isInput: Bool
    let isOutput: Bool
    let transportType: String
}

// MARK: - Audio Device Manager

@MainActor
class AudioDeviceManager: ObservableObject {
    static let shared = AudioDeviceManager()

    @Published var outputDevices: [AudioDevice] = []
    @Published var inputDevices: [AudioDevice] = []
    
    private var isUpdatingFromSystem = false
    
    @Published var inputLevel: Float = 0.0
    @Published var outputMuted: Bool = false
    @Published var inputMuted: Bool = false
    @Published var outputBalance: Float = 0.5
    @Published var hasBalanceControl: Bool = false
    @Published var availableSampleRates: [Double] = []
    @Published var currentSampleRate: Double = 0
    @Published var isLoopbackActive: Bool = false
    @Published var isInputTabActive: Bool = false {
        didSet {
            sharedLevelContainer.isInputActive = isInputTabActive
        }
    }
    
    private var captureTask: Task<Void, Never>?
    nonisolated let sharedLevelContainer = AtomicLevelContainer()
    
    private var activeIOProcID: AudioDeviceIOProcID?
    private var monitoredDeviceID: AudioObjectID = 0
    private var levelTimer: Timer?
    
    // MARK: - Selected Devices
    
    @Published var selectedOutputDeviceID: AudioObjectID = 0 {
        didSet {
            guard !isUpdatingFromSystem else { return }
            if selectedOutputDeviceID != 0 && selectedOutputDeviceID != getActiveDeviceID(isInput: false) {
                setActiveDevice(selectedOutputDeviceID, isInput: false)
            }
            updateVolumeFromSystem(isInput: false)
        refreshExtendedAudioControls()
        }
    }
    
    @Published var selectedInputDeviceID: AudioObjectID = 0 {
        didSet {
            guard !isUpdatingFromSystem else { return }
            if selectedInputDeviceID != 0 && selectedInputDeviceID != getActiveDeviceID(isInput: true) {
                setActiveDevice(selectedInputDeviceID, isInput: true)
            }
            updateVolumeFromSystem(isInput: true)
        refreshExtendedAudioControls()
            
            Task {
                startAudioCapture(for: selectedInputDeviceID)
            }
        }
    }
    
    // MARK: - Volumes
    
    @Published var outputVolume: Float = 0.0 {
        didSet {
            guard !isUpdatingFromSystem, selectedOutputDeviceID != 0 else { return }
            let currentSysVol = getVolume(for: selectedOutputDeviceID, isInput: false)
            if abs(outputVolume - currentSysVol) > 0.001 {
                setVolume(outputVolume, for: selectedOutputDeviceID, isInput: false)
            }
        }
    }
    
    @Published var inputVolume: Float = 0.0 {
        didSet {
            guard !isUpdatingFromSystem, selectedInputDeviceID != 0 else { return }
            let currentSysVol = getVolume(for: selectedInputDeviceID, isInput: true)
            if abs(inputVolume - currentSysVol) > 0.001 {
                setVolume(inputVolume, for: selectedInputDeviceID, isInput: true)
            }
        }
    }
    
    // MARK: - Initialization
    
    init() {
        sharedLevelContainer.value = 0.0
        sharedLevelContainer.isInputActive = false
        updateDevices()
        
        isUpdatingFromSystem = true
        let defaultOutputID = getActiveDeviceID(isInput: false) ?? 0
        selectedOutputDeviceID = defaultOutputID != 0 ? defaultOutputID : (outputDevices.first?.id ?? 0)
        
        let defaultInputID = getActiveDeviceID(isInput: true) ?? 0
        selectedInputDeviceID = defaultInputID != 0 ? defaultInputID : (inputDevices.first?.id ?? 0)
        isUpdatingFromSystem = false
        
        updateVolumeFromSystem(isInput: false)
        refreshExtendedAudioControls()
        updateVolumeFromSystem(isInput: true)
        refreshExtendedAudioControls()
        setupSystemListeners()
        
        if selectedInputDeviceID != 0 {
            startAudioCapture(for: selectedInputDeviceID)
        }
    }
    
    deinit {
        captureTask?.cancel()
        
        let procID = activeIOProcID
        let deviceID = monitoredDeviceID
        if let procID = procID, deviceID != 0 {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
    }
    
    
    // MARK: - Audio Capture Control
    
    private func startAudioCapture(for deviceID: AudioObjectID) {
        stopAudioCapture()
        guard deviceID != 0 else { return }

        captureTask = Task {
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            if status == .notDetermined {
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                guard granted else {
                    print("Microphone access denied by the user.")
                    return
                }
            } else if status == .denied || status == .restricted {
                print("Microphone access is denied in Mac System Settings.")
                return
            }
            
            monitoredDeviceID = deviceID
            sharedLevelContainer.value = 0.0
            
            let info = Unmanaged.passUnretained(self).toOpaque()
            var procID: AudioDeviceIOProcID?
            _ = AudioDeviceCreateIOProcID(deviceID, audioDeviceIOCallback, info, &procID)
            
            activeIOProcID = procID
            if let validProcID = procID, self.isInputTabActive {
                AudioDeviceStart(deviceID, validProcID)
                
                startUIUpdateTask()
            }
        }
    }
    
    /// Extracted into a separate method so that the UI update timer can be triggered both when the device changes and when the "Login" button is pressed.
    private func startUIUpdateTask() {
        captureTask?.cancel()
        
        captureTask = Task { @MainActor in
            while !Task.isCancelled {
                let rawValue = self.sharedLevelContainer.value
                if rawValue >= self.inputLevel {
                    self.inputLevel = rawValue
                } else {
                    self.inputLevel = self.inputLevel * 0.85 + rawValue * 0.15
                }
                
                if self.inputLevel < 0.01 {
                    self.inputLevel = 0.0
                }
                
                try? await Task.sleep(nanoseconds: 33_333_333)
            }
        }
    }
    
    private func stopAudioCapture() {
        captureTask?.cancel()
        captureTask = nil
        
        if let procID = activeIOProcID, monitoredDeviceID != 0 {
            AudioDeviceStop(monitoredDeviceID, procID)
            AudioDeviceDestroyIOProcID(monitoredDeviceID, procID)
        }
        
        activeIOProcID = nil
        monitoredDeviceID = 0
        inputLevel = 0.0
        sharedLevelContainer.value = 0.0
    }
    
    // MARK: - Interface Actions (Interface button controls)
    
    func activateInputTab() {
        guard !isInputTabActive else { return }
        isInputTabActive = true
        
        if let procID = activeIOProcID, monitoredDeviceID != 0 {
            AudioDeviceStart(monitoredDeviceID, procID)
            startUIUpdateTask()
        } else if selectedInputDeviceID != 0 {
            startAudioCapture(for: selectedInputDeviceID)
        }
    }
    
    /// Triggering an action in SwiftUI when navigating to the "Log Out" tab
    func deactivateInputTab() {
        stopRecording()
        stopMicLoopback()
        guard isInputTabActive else { return }
        isInputTabActive = false
        captureTask?.cancel()
        captureTask = nil
        inputLevel = 0.0
        sharedLevelContainer.value = 0.0
        
        if let procID = activeIOProcID, monitoredDeviceID != 0 {
            AudioDeviceStop(monitoredDeviceID, procID)
        }
    }
    
    // MARK: - Public Device Management
    
    func updateDevices() {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize)
        guard status == noErr && dataSize > 0 else { return }
        
        let deviceCount = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var deviceIDs = [AudioObjectID](repeating: 0, count: deviceCount)
        
        status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceIDs)
        guard status == noErr else { return }
        
        var outputs: [AudioDevice] = []
        var inputs: [AudioDevice] = []
        
        for id in deviceIDs {
            var testAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var testSize: UInt32 = 0
            let testStatus = AudioObjectGetPropertyDataSize(id, &testAddress, 0, nil, &testSize)
            guard testStatus == noErr else { continue }
            
            let name = getDeviceName(id)
            let transport = getDeviceTransportType(id)
            
            let hasInputStreams = hasStreams(id, isInput: true)
            let hasOutputStreams = hasStreams(id, isInput: false)
            
            if hasOutputStreams {
                outputs.append(AudioDevice(id: id, name: name, isInput: false, isOutput: true, transportType: transport))
            }
            if hasInputStreams {
                inputs.append(AudioDevice(id: id, name: name, isInput: true, isOutput: false, transportType: transport))
            }
        }
        
        self.outputDevices = outputs
        self.inputDevices = inputs
    }
    
    func updateActiveDeviceFromSystem() {
        isUpdatingFromSystem = true
        if let currentActiveOutputID = getActiveDeviceID(isInput: false), self.selectedOutputDeviceID != currentActiveOutputID {
            self.selectedOutputDeviceID = currentActiveOutputID
        }
        if let currentActiveInputID = getActiveDeviceID(isInput: true), self.selectedInputDeviceID != currentActiveInputID {
            self.selectedInputDeviceID = currentActiveInputID
        }
        isUpdatingFromSystem = false
        
        updateVolumeFromSystem(isInput: false)
        refreshExtendedAudioControls()
        updateVolumeFromSystem(isInput: true)
        refreshExtendedAudioControls()
    }
    
    func updateVolumeFromSystem(isInput: Bool) {
        let deviceID = isInput ? selectedInputDeviceID : selectedOutputDeviceID
        guard deviceID != 0 else { return }
        
        let sysVolume = getVolume(for: deviceID, isInput: isInput)
        
        isUpdatingFromSystem = true
        if isInput {
            if abs(self.inputVolume - sysVolume) > 0.001 { self.inputVolume = sysVolume }
        } else {
            if abs(self.outputVolume - sysVolume) > 0.001 { self.outputVolume = sysVolume }
        }
        isUpdatingFromSystem = false
    }
    
    private func setupSystemListeners() {
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("com.apple.audio.SystemAudioSettingsDidChangeNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateDevices()
                self?.updateActiveDeviceFromSystem()
            }
        }
    }
    
    
    
    private func getVolume(for deviceID: AudioObjectID, isInput: Bool) -> Float {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var volume: Float = 0.0
        var dataSize: UInt32 = 0
        
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &propertyAddress, 0, nil, &dataSize)
        guard sizeStatus == noErr && dataSize > 0 else { return 0.0 }
        
        var status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &dataSize, &volume)
        if status == noErr { return volume }
        
        propertyAddress.mElement = 1
        status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &dataSize, &volume)
        if status == noErr { return volume }
        
        return 0.0
    }
    
    private func setVolume(_ value: Float, for deviceID: AudioObjectID, isInput: Bool) {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var volume = value
        let dataSize = UInt32(MemoryLayout<Float>.size)
        
        var isWritable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(deviceID, &propertyAddress, &isWritable)
        
        if status == noErr && isWritable.boolValue {
            _ = AudioObjectSetPropertyData(deviceID, &propertyAddress, 0, nil, dataSize, &volume)
        } else {
            propertyAddress.mElement = 1
            _ = AudioObjectSetPropertyData(deviceID, &propertyAddress, 0, nil, dataSize, &volume)
            propertyAddress.mElement = 2
            _ = AudioObjectSetPropertyData(deviceID, &propertyAddress, 0, nil, dataSize, &volume)
        }
    }
    
    private func getDeviceName(_ id: AudioObjectID) -> String {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(id, &propertyAddress, 0, nil, &dataSize)
        guard sizeStatus == noErr && dataSize > 0 else { return "Unknown Device" }
        
        var maxName: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(id, &propertyAddress, 0, nil, &dataSize, &maxName)
        
        if status == noErr, let name = maxName?.takeRetainedValue() {
            return name as String
        }
        return "Unknown Device"
    }
    
    private func getDeviceTransportType(_ id: AudioObjectID) -> String {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = UInt32(MemoryLayout<UInt32>.size)
        var transportType: UInt32 = 0
        
        let status = AudioObjectGetPropertyData(id, &propertyAddress, 0, nil, &dataSize, &transportType)
        guard status == noErr else { return "USB" }
        
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: return "Встроенный"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        default: return "USB"
        }
    }
    
    private func hasStreams(_ id: AudioObjectID, isInput: Bool) -> Bool {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(id, &propertyAddress, 0, nil, &dataSize)
        guard status == noErr && dataSize > 0 else { return false }
        
        let streamCount = Int(dataSize) / MemoryLayout<AudioStreamID>.size
        return streamCount > 0
    }
    
    private func getActiveDeviceID(isInput: Bool) -> AudioObjectID? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var deviceID = AudioObjectID()
        var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)
        let sizeStatus = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize)
        guard sizeStatus == noErr && dataSize > 0 else { return nil }
        
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, &dataSize, &deviceID)
        return status == noErr ? deviceID : nil
    }
    
    private func setActiveDevice(_ id: AudioObjectID, isInput: Bool) {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var deviceID = id
        let dataSize = UInt32(MemoryLayout<AudioObjectID>.size)
        
        _ = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propertyAddress, 0, nil, dataSize, &deviceID)
    }

    // MARK: - Mute, Sample Rate, Balance & Mic Loopback

    private var loopbackEngine: AVAudioEngine?

    func refreshExtendedAudioControls() {
        if selectedOutputDeviceID != 0 {
            outputMuted = getMute(for: selectedOutputDeviceID, isInput: false)
            let bal = getBalance(for: selectedOutputDeviceID)
            hasBalanceControl = (bal != nil)
            outputBalance = bal ?? 0.5
        }
        if selectedInputDeviceID != 0 {
            inputMuted = getMute(for: selectedInputDeviceID, isInput: true)
        }
        let activeID = selectedOutputDeviceID != 0 ? selectedOutputDeviceID : selectedInputDeviceID
        if activeID != 0 {
            currentSampleRate = getSampleRate(for: activeID)
            availableSampleRates = getAvailableSampleRates(for: activeID)
        }
    }

    func refreshSampleRates(isInput: Bool) {
        let devID = isInput ? selectedInputDeviceID : selectedOutputDeviceID
        guard devID != 0 else { return }
        currentSampleRate = getSampleRate(for: devID)
        availableSampleRates = getAvailableSampleRates(for: devID)
    }

    func toggleMute(isInput: Bool) {
        let devID = isInput ? selectedInputDeviceID : selectedOutputDeviceID
        guard devID != 0 else { return }
        let next = !(isInput ? inputMuted : outputMuted)
        setMute(next, for: devID, isInput: isInput)
        if isInput { inputMuted = next } else { outputMuted = next }
    }

    func setOutputBalance(_ value: Float) {
        let clamped = min(max(value, 0.0), 1.0)
        outputBalance = clamped
        guard selectedOutputDeviceID != 0 else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainBalance),
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var val = clamped
        let size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectSetPropertyData(selectedOutputDeviceID, &addr, 0, nil, size, &val)
    }

    func setSampleRate(_ rate: Double, isInput: Bool) {
        let devID = isInput ? selectedInputDeviceID : selectedOutputDeviceID
        guard devID != 0 else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var val = Float64(rate)
        let size = UInt32(MemoryLayout<Float64>.size)
        if AudioObjectSetPropertyData(devID, &addr, 0, nil, size, &val) == noErr {
            currentSampleRate = rate
        }
    }

    func toggleMicLoopback() {
        if isLoopbackActive {
            stopMicLoopback()
        } else {
            startMicLoopback()
        }
    }

    private func startMicLoopback() {
        stopMicLoopback()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        engine.connect(input, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.85
        do {
            try engine.start()
            loopbackEngine = engine
            isLoopbackActive = true
        } catch {
            isLoopbackActive = false
        }
    }

    func stopMicLoopback() {
        loopbackEngine?.stop()
        loopbackEngine = nil
        isLoopbackActive = false
    }

    private func getMute(for deviceID: AudioObjectID, isInput: Bool) -> Bool {
        let scope = isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr {
            return muted != 0
        }
        return false
    }

    private func setMute(_ muted: Bool, for deviceID: AudioObjectID, isInput: Bool) {
        let scope = isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &val)
    }

    private func getBalance(for deviceID: AudioObjectID) -> Float? {
        var addr = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainBalance),
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return nil }
        var bal: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &bal) == noErr else { return nil }
        return bal
    }

    private func getSampleRate(for deviceID: AudioObjectID) -> Double {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &rate)
        return rate
    }

    private func getAvailableSampleRates(for deviceID: AudioObjectID) -> [Double] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: count)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &ranges) == noErr else { return [] }

        let standard: [Double] = [44100, 48000, 88200, 96000, 176400, 192000]
        var supported: Set<Double> = []
        for r in ranges {
            if r.mMinimum == r.mMaximum {
                supported.insert(r.mMinimum)
            } else {
                for s in standard where s >= r.mMinimum && s <= r.mMaximum {
                    supported.insert(s)
                }
            }
        }
        return supported.sorted()
    }


    @Published var isRecording: Bool = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var lastRecordingURL: URL?

    private var recordEngine: AVAudioEngine?
    private var recordingFile: AVAudioFile?
    private var recordingTimerTask: Task<Void, Never>?

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func actualNominalSampleRate(for deviceID: AudioObjectID) -> Double {
        guard deviceID != 0 else { return currentSampleRate > 0 ? currentSampleRate : 48_000 }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let err = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &rate)
        if err == noErr && rate > 0 {
            return rate
        }
        return currentSampleRate > 0 ? currentSampleRate : 48_000
    }

    func startRecording() {
        guard !isRecording else { return }

        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Music/MacInfo", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let fileURL = folder.appendingPathComponent("MacInfo_\(formatter.string(from: Date())).wav")

        sharedLevelContainer.beginRecording(to: fileURL, sampleRate: actualNominalSampleRate(for: monitoredDeviceID))
        lastRecordingURL = fileURL
        latestMediaURL = fileURL
        recordingDuration = 0
        isRecording = true

        let targetID = selectedInputDeviceID != 0 ? selectedInputDeviceID : monitoredDeviceID
        if targetID != 0 {
            if monitoredDeviceID != targetID, let oldProc = activeIOProcID, monitoredDeviceID != 0 {
                AudioDeviceStop(monitoredDeviceID, oldProc)
                AudioDeviceDestroyIOProcID(monitoredDeviceID, oldProc)
                activeIOProcID = nil
            }
            monitoredDeviceID = targetID
            if activeIOProcID == nil {
                let info = Unmanaged.passUnretained(self).toOpaque()
                var procID: AudioDeviceIOProcID?
                if AudioDeviceCreateIOProcID(targetID, audioDeviceIOCallback, info, &procID) == noErr {
                    activeIOProcID = procID
                }
            }
            if let procID = activeIOProcID {
                AudioDeviceStart(targetID, procID)
            }
        } else {
            activateInputTab()
        }

        recordingTimerTask?.cancel()
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.isRecording else { break }
                self.recordingDuration += 0.5
            }
        }
    }

    func stopRecording() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        if let url = sharedLevelContainer.endRecording() {
            lastRecordingURL = url
        }
        isRecording = false
        stopMicLoopback()
        if let procID = activeIOProcID, monitoredDeviceID != 0 {
            AudioDeviceStop(monitoredDeviceID, procID)
            AudioDeviceDestroyIOProcID(monitoredDeviceID, procID)
            activeIOProcID = nil
        }
        inputLevel = 0.0
        sharedLevelContainer.value = 0.0
    }

    @Published var isRecordingVideo: Bool = false
    @Published var videoRecordingDuration: TimeInterval = 0
    @Published var lastVideoURL: URL?
    @Published var lastScreenshotURL: URL?
    @Published var isRecordingScreen: Bool = false
    @Published var screenRecordingDuration: TimeInterval = 0
    private var screenTimerTask: Task<Void, Never>?

    public var recordScreenAsGIF: Bool = false
    func startScreenRecording(mode: ScreenCaptureMode, audio: ScreenAudioOption = .systemOnly, window: ShareableWindowInfo? = nil) {
        if isRecordingScreen { stopScreenRecording(); return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            var region: CGRect? = nil
            var chosenWindow: SCWindow? = window?.window
            if mode == .selection {
                region = await ScreenRecorder.shared.selectRegion()
                guard region != nil else { return }
            } else if mode == .window && chosenWindow == nil {
                chosenWindow = await ScreenRecorder.shared.selectWindowByClick()
                guard chosenWindow != nil else { return }
            }
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MacInfo", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let url = folder.appendingPathComponent("Screen_\(fmt.string(from: Date())).mov")

            let ok = await ScreenRecorder.shared.start(mode: mode, audio: audio, targetWindow: chosenWindow, region: region, to: url) { [weak self] saved in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.screenTimerTask?.cancel(); self.screenTimerTask = nil; self.isRecordingScreen = false
                    if let saved, FileManager.default.fileExists(atPath: saved.path) {
                        self.lastVideoURL = saved
                        self.latestMediaURL = saved
                        if self.recordScreenAsGIF {
                            self.recordScreenAsGIF = false
                            let dur = max(0.5, self.screenRecordingDuration)
                            if let gifURL = await VideoProcessingTools.exportGIF(sourceURL: saved, startSec: 0, endSec: dur, fps: 12) {
                                try? FileManager.default.removeItem(at: saved)
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.writeObjects(Array(arrayLiteral: gifURL as NSURL))
                                NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: gifURL))
                            }
                        } else {
                            VideoEditorController.shared.handleNewVideo(at: saved)
                        }
                    }
                }
            }
            guard ok else { return }
            if mode == .fullScreenCamera {
                CameraOverlayController.shared.show()
            }
            self.screenRecordingDuration = 0; self.isRecordingScreen = true
            self.screenTimerTask?.cancel()
            self.screenTimerTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, let self, self.isRecordingScreen else { break }
                    self.screenRecordingDuration += 0.5
                }
            }
        }
    }

    func stopScreenRecording() {
        screenTimerTask?.cancel(); screenTimerTask = nil
        CameraOverlayController.shared.hide()
        ScreenRecorder.shared.stop()
        isRecordingScreen = false
    }

    func takeScreenshot(mode: ScreenCaptureMode) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let folder = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Pictures/MacInfo", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let url = folder.appendingPathComponent("Shot_\(fmt.string(from: Date())).png")
            let ok = await ScreenRecorder.shared.captureScreenshot(mode: mode, to: url)
            if ok, FileManager.default.fileExists(atPath: url.path) {
                self.lastScreenshotURL = url
                self.latestMediaURL = url
                ScreenshotEditorController.shared.handleNewScreenshot(at: url)
            }
        }
    }

    @Published var latestMediaURL: URL?

    private var videoSession: AVCaptureSession?
    private var videoOutput: AVCaptureMovieFileOutput?
    private var videoTimerTask: Task<Void, Never>?

    func toggleVideoRecording() {
        if isRecordingVideo { stopVideoRecording() } else { startVideoRecording() }
    }

    func startVideoRecording() {
        guard !isRecordingVideo else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                guard await AVCaptureDevice.requestAccess(for: .video) else { return }
            } else if status == .denied || status == .restricted {
                return
            }
            guard let cam = CameraOverlayController.preferredVideoDevice(),
                  let camIn = try? AVCaptureDeviceInput(device: cam) else { return }

            let session = AVCaptureSession()
            session.beginConfiguration()
            if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            if session.canAddInput(camIn) { session.addInput(camIn) }
            if let mic = AVCaptureDevice.default(for: .audio),
               let micIn = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(micIn) {
                session.addInput(micIn)
            }
            let output = AVCaptureMovieFileOutput()
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()

            let folder = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Movies/MacInfo", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let url = folder.appendingPathComponent("MacInfo_\(fmt.string(from: Date())).mov")

            self.videoSession = session
            self.videoOutput = output
            self.lastVideoURL = url
            self.latestMediaURL = url
            self.videoRecordingDuration = 0
            self.isRecordingVideo = true

            nonisolated(unsafe) let captureSession = session
            nonisolated(unsafe) let movieOutput = output
            DispatchQueue.global(qos: .userInitiated).async {
                captureSession.startRunning()
                DispatchQueue.main.async {
                    movieOutput.startRecording(to: url, recordingDelegate: VideoRecordingSink.shared)
                }
            }
            self.videoTimerTask?.cancel()
            self.videoTimerTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, let self, self.isRecordingVideo else { break }
                    self.videoRecordingDuration += 0.5
                }
            }
        }
    }

    func stopVideoRecording() {
        videoTimerTask?.cancel()
        videoTimerTask = nil
        videoOutput?.stopRecording()
        let session = videoSession
        videoSession = nil
        videoOutput = nil
        isRecordingVideo = false
        if let session {
            nonisolated(unsafe) let captureSession = session
            DispatchQueue.global(qos: .userInitiated).async { captureSession.stopRunning() }
        }
        if !isRecording {
            stopMicLoopback()
            if let procID = activeIOProcID, monitoredDeviceID != 0 {
                AudioDeviceStop(monitoredDeviceID, procID)
                AudioDeviceDestroyIOProcID(monitoredDeviceID, procID)
                activeIOProcID = nil
            }
            inputLevel = 0.0
            sharedLevelContainer.value = 0.0
        }
    }
}

private final class VideoRecordingSink: NSObject, AVCaptureFileOutputRecordingDelegate {
    static let shared = VideoRecordingSink()
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in
            if FileManager.default.fileExists(atPath: outputFileURL.path) {
                VideoEditorController.shared.handleNewVideo(at: outputFileURL)
            }
        }
    }


    

    

}

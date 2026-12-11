import Foundation
import CoreAudio
import AppKit
import Combine

public struct AudioInputDevice: Identifiable, Equatable, Sendable {
    public let id: AudioDeviceID
    public let name: String
    public let isDefault: Bool

    public init(id: AudioDeviceID, name: String, isDefault: Bool) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
    }
}

@MainActor
public final class AudioDeviceManager: ObservableObject {
    @Published public private(set) var inputDevices: [AudioInputDevice] = []
    @Published public private(set) var defaultInputDeviceName: String = "システムデフォルト"

    private var refreshTask: Task<Void, Never>?

    public init() {
        refreshDevices()
    }

    deinit {
        refreshTask?.cancel()
    }

    public func refreshDevices() {
        refreshTask?.cancel()
        refreshTask = Task.detached(priority: .utility) { [weak self] in
            let snapshot = Self.enumerateInputDevicesSnapshot()
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.inputDevices = snapshot.devices
                self.defaultInputDeviceName = snapshot.defaultName
            }
        }
    }

    public func openSoundInputSettings() {
        openSystemSettings(candidates: [
            "x-apple.systempreferences:com.apple.Sound-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.sound?input"
        ])
    }

    public func openPrivacyMicSettings() {
        openSystemSettings(candidates: [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone"
        ])
    }

    public func openPrivacySpeechSettings() {
        openSystemSettings(candidates: [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_SpeechRecognition"
        ])
    }

    private func openSystemSettings(candidates: [String]) {
        for urlString in candidates {
            if let url = URL(string: urlString), NSWorkspace.shared.open(url) {
                return
            }
        }
        if let fallbackURL = URL(string: "x-apple.systempreferences:") {
            NSWorkspace.shared.open(fallbackURL)
        }
    }

    private nonisolated static func enumerateInputDevicesSnapshot() -> (devices: [AudioInputDevice], defaultName: String) {
        let defaultID = fetchDefaultInputDeviceID()
        let allDeviceIDs = fetchAllAudioDeviceIDs()

        var devices: [AudioInputDevice] = []
        devices.reserveCapacity(allDeviceIDs.count)

        for deviceID in allDeviceIDs {
            guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { continue }
            guard fetchInputChannelCount(for: deviceID) >= 1 else { continue }
            let name = fetchDeviceName(for: deviceID) ?? "不明な入力デバイス (\(deviceID))"
            let isDefault = (defaultID == deviceID)
            devices.append(AudioInputDevice(id: deviceID, name: name, isDefault: isDefault))
        }

        devices.sort { lhs, rhs in
            if lhs.isDefault != rhs.isDefault {
                return lhs.isDefault
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        let defaultName: String
        if let defaultDevice = devices.first(where: { $0.isDefault }) {
            defaultName = defaultDevice.name
        } else if let defaultID, let fallbackName = fetchDeviceName(for: defaultID) {
            defaultName = fallbackName
        } else {
            defaultName = "システムデフォルト"
        }

        return (devices, defaultName)
    }

    private nonisolated static func fetchDefaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let systemObj = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectHasProperty(systemObj, &address) else { return nil }

        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var propertySize = UInt32(MemoryLayout<AudioDeviceID>.size)

        let status = AudioObjectGetPropertyData(
            systemObj,
            &address,
            0,
            nil,
            &propertySize,
            &deviceID
        )

        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return deviceID
    }

    private nonisolated static func fetchAllAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let systemObj = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectHasProperty(systemObj, &address) else { return [] }

        for _ in 0..<2 {
            var propertySize: UInt32 = 0
            let sizeStatus = AudioObjectGetPropertyDataSize(
                systemObj,
                &address,
                0,
                nil,
                &propertySize
            )

            guard sizeStatus == noErr, propertySize > 0 else { return [] }

            let deviceCount = Int(propertySize) / MemoryLayout<AudioDeviceID>.size
            guard deviceCount > 0 else { return [] }

            var deviceIDs = [AudioDeviceID](repeating: AudioDeviceID(kAudioObjectUnknown), count: deviceCount)
            var actualSize = propertySize

            let dataStatus = AudioObjectGetPropertyData(
                systemObj,
                &address,
                0,
                nil,
                &actualSize,
                &deviceIDs
            )

            if dataStatus == noErr {
                let validCount = min(deviceCount, Int(actualSize) / MemoryLayout<AudioDeviceID>.size)
                return Array(deviceIDs.prefix(validCount))
            }
            if dataStatus != kAudioHardwareBadPropertySizeError {
                return []
            }
        }
        return []
    }

    private nonisolated static func fetchInputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )

        guard AudioObjectHasProperty(deviceID, &address) else { return 0 }

        for _ in 0..<2 {
            var propertySize: UInt32 = 0
            let sizeStatus = AudioObjectGetPropertyDataSize(
                deviceID,
                &address,
                0,
                nil,
                &propertySize
            )

            guard sizeStatus == noErr, propertySize >= UInt32(MemoryLayout<UInt32>.size) else { return 0 }

            let allocBytes = max(Int(propertySize), MemoryLayout<AudioBufferList>.size)
            let rawPointer = UnsafeMutableRawPointer.allocate(
                byteCount: allocBytes,
                alignment: MemoryLayout<AudioBufferList>.alignment
            )
            defer { rawPointer.deallocate() }
            rawPointer.initializeMemory(as: UInt8.self, repeating: 0, count: allocBytes)

            var actualSize = propertySize
            let dataStatus = AudioObjectGetPropertyData(
                deviceID,
                &address,
                0,
                nil,
                &actualSize,
                rawPointer
            )

            if dataStatus == kAudioHardwareBadPropertySizeError {
                continue
            }
            guard dataStatus == noErr, actualSize >= UInt32(MemoryLayout<UInt32>.size) else { return 0 }

            let bufferListPointer = rawPointer.bindMemory(to: AudioBufferList.self, capacity: 1)
            let bufferCount = Int(bufferListPointer.pointee.mNumberBuffers)
            guard bufferCount > 0 else { return 0 }

            let headerOffset = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers) ?? MemoryLayout<UInt32>.size
            let requiredBytes = headerOffset + bufferCount * MemoryLayout<AudioBuffer>.stride
            guard Int(actualSize) >= requiredBytes, allocBytes >= requiredBytes else { return 0 }

            let buffers = UnsafeMutableAudioBufferListPointer(bufferListPointer)
            return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        }

        return 0
    }

    private nonisolated static func fetchDeviceName(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var rawRef: UnsafeRawPointer?
        var propertySize = UInt32(MemoryLayout<UnsafeRawPointer?>.size)

        let status = AudioObjectGetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            &propertySize,
            &rawRef
        )

        guard status == noErr,
              propertySize == UInt32(MemoryLayout<UnsafeRawPointer?>.size),
              let ptr = rawRef else {
            return nil
        }

        let cfObj = Unmanaged<CFTypeRef>.fromOpaque(ptr).takeRetainedValue()
        guard CFGetTypeID(cfObj) == CFStringGetTypeID(),
              let cfString = cfObj as? String else {
            return nil
        }
        return cfString
    }
}

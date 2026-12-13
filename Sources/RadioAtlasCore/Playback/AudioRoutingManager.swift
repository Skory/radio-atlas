import Foundation
import AppKit
import AVFoundation
import CoreAudio

@MainActor
public final class AudioRoutingManager {
    public private(set) var availableOutputs: [AudioRouteInfo] = []
    public private(set) var defaultSystemOutput: AudioRouteInfo?
    public private(set) var selectedOutputUID: String = ""
    public private(set) var multipleAirPlayRoutesDetected: Bool = false
    public private(set) var isExternalAirPlayActive: Bool = false

    public var onRoutesChanged: (@MainActor () -> Void)?
    public var onSelectedOutputDisconnected: (@MainActor (String) -> Void)?
    public var onSelectedOutputReconnected: (@MainActor (String) -> Void)?

    private let routeDetector = AVRouteDetector()
    nonisolated(unsafe) private var routeDetectorObserver: NSObjectProtocol?
    nonisolated(unsafe) private var appActiveObserver: NSObjectProtocol?
    nonisolated(unsafe) private var appResignObserver: NSObjectProtocol?
    nonisolated(unsafe) private var devicesListenerBlock: AudioObjectPropertyListenerBlock?
    nonisolated(unsafe) private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var missingSelectedUID: String?

    public init() {
        refreshOutputs()
        installCoreAudioListeners()
        installRouteDetector()
    }

    deinit {
        if let observer = routeDetectorObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = appActiveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = appResignObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        routeDetector.isRouteDetectionEnabled = false
        removeCoreAudioListeners()
    }

    public var outputChoices: [AudioRouteInfo] {
        [.systemDefault] + availableOutputs
    }

    public var activeSummary: ActiveRouteSummary {
        if isExternalAirPlayActive {
            let airPlayDevice = availableOutputs.first(where: { $0.id == selectedOutputUID && $0.isRemoteAirPlay })
                ?? defaultSystemOutput.flatMap({ $0.isRemoteAirPlay ? $0 : nil })
            let label = airPlayDevice?.name ?? "AirPlay"
            return ActiveRouteSummary(
                destinationName: label,
                isRemoteAirPlay: true,
                isMultiRouteAvailable: multipleAirPlayRoutesDetected,
                selectedOutputUID: selectedOutputUID
            )
        }

        if !selectedOutputUID.isEmpty,
           let matched = availableOutputs.first(where: { $0.id == selectedOutputUID }) {
            return ActiveRouteSummary(
                destinationName: matched.name,
                isRemoteAirPlay: matched.isRemoteAirPlay,
                isMultiRouteAvailable: multipleAirPlayRoutesDetected,
                selectedOutputUID: selectedOutputUID
            )
        }

        if let defaultOut = defaultSystemOutput {
            return ActiveRouteSummary(
                destinationName: defaultOut.name,
                isRemoteAirPlay: defaultOut.isRemoteAirPlay,
                isMultiRouteAvailable: multipleAirPlayRoutesDetected,
                selectedOutputUID: ""
            )
        }

        return ActiveRouteSummary(
            destinationName: "System default",
            isRemoteAirPlay: false,
            isMultiRouteAvailable: multipleAirPlayRoutesDetected,
            selectedOutputUID: ""
        )
    }

    public func setRouteDetectionActive(_ active: Bool) {
        routeDetector.isRouteDetectionEnabled = active
        multipleAirPlayRoutesDetected = routeDetector.multipleRoutesDetected
    }

    public func updateExternalPlaybackActive(_ active: Bool) {
        guard isExternalAirPlayActive != active else { return }
        isExternalAirPlayActive = active
        onRoutesChanged?()
    }

    public func applySelectedOutput(_ uid: String, to player: AVPlayer) {
        let trimmed = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedOutputUID = trimmed
        missingSelectedUID = nil

        if trimmed.isEmpty {
            player.audioOutputDeviceUniqueID = nil
        } else if availableOutputs.contains(where: { $0.id == trimmed }) {
            player.audioOutputDeviceUniqueID = trimmed
        } else {
            // Selected device not currently attached; fall back to system default until it returns.
            player.audioOutputDeviceUniqueID = nil
            missingSelectedUID = trimmed
        }
        onRoutesChanged?()
    }

    public func label(for outputUID: String) -> String {
        if outputUID.isEmpty { return "System default" }
        return availableOutputs.first(where: { $0.id == outputUID })?.name ?? outputUID
    }

    public func refreshOutputs() {
        let previousAvailable = Set(availableOutputs.map(\.id))
        let (outputs, defaultOutput) = Self.enumerateCoreAudioOutputs()
        self.availableOutputs = outputs
        self.defaultSystemOutput = defaultOutput

        let currentAvailable = Set(outputs.map(\.id))
        if !selectedOutputUID.isEmpty {
            let wasPresent = previousAvailable.contains(selectedOutputUID)
            let isPresent = currentAvailable.contains(selectedOutputUID)
            if wasPresent && !isPresent {
                missingSelectedUID = selectedOutputUID
                onSelectedOutputDisconnected?(selectedOutputUID)
            } else if !wasPresent && isPresent && missingSelectedUID == selectedOutputUID {
                missingSelectedUID = nil
                onSelectedOutputReconnected?(selectedOutputUID)
            }
        }
        onRoutesChanged?()
    }

    private func installRouteDetector() {
        routeDetector.isRouteDetectionEnabled = true
        multipleAirPlayRoutesDetected = routeDetector.multipleRoutesDetected
        routeDetectorObserver = NotificationCenter.default.addObserver(
            forName: .AVRouteDetectorMultipleRoutesDetectedDidChange,
            object: routeDetector,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.multipleAirPlayRoutesDetected = self.routeDetector.multipleRoutesDetected
                self.onRoutesChanged?()
            }
        }
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setRouteDetectionActive(true)
            }
        }
        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setRouteDetectionActive(false)
            }
        }
    }

    private func installCoreAudioListeners() {
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshOutputs()
            }
        }
        self.devicesListenerBlock = devicesBlock
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            DispatchQueue.main,
            devicesBlock
        )

        var defaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshOutputs()
            }
        }
        self.defaultDeviceListenerBlock = defaultBlock
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultAddress,
            DispatchQueue.main,
            defaultBlock
        )
    }

    private nonisolated func removeCoreAudioListeners() {
        if let block = devicesListenerBlock {
            var devicesAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &devicesAddress,
                DispatchQueue.main,
                block
            )
            devicesListenerBlock = nil
        }
        if let block = defaultDeviceListenerBlock {
            var defaultAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &defaultAddress,
                DispatchQueue.main,
                block
            )
            defaultDeviceListenerBlock = nil
        }
    }

    // MARK: - CoreAudio Enumeration

    public nonisolated static func enumerateCoreAudioOutputs() -> ([AudioRouteInfo], AudioRouteInfo?) {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        let defaultDeviceID = readDefaultOutputDeviceID(systemObject: systemObject)

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return ([], nil)
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return ([], nil)
        }

        var outputs: [AudioRouteInfo] = []
        var defaultRoute: AudioRouteInfo?

        for deviceID in deviceIDs {
            guard hasOutputChannels(deviceID: deviceID),
                  let uid = readCFStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID),
                  !uid.isEmpty else {
                continue
            }
            let rawName = readCFStringProperty(deviceID: deviceID, selector: kAudioObjectPropertyName) ?? uid
            let cleanName = TextSanitizer.clean(rawName, limit: 160)
            let kind = classifyTransport(deviceID: deviceID)
            let isDefault = (deviceID == defaultDeviceID)
            let route = AudioRouteInfo(
                id: uid,
                name: cleanName.isEmpty ? uid : cleanName,
                kind: kind,
                isDefault: isDefault
            )
            outputs.append(route)
            if isDefault {
                defaultRoute = route
            }
        }

        outputs.sort { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            if lhs.isRemoteAirPlay != rhs.isRemoteAirPlay { return lhs.isRemoteAirPlay }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return (outputs, defaultRoute)
    }

    private nonisolated static func readDefaultOutputDeviceID(systemObject: AudioObjectID) -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &deviceID) == noErr else {
            return 0
        }
        return deviceID
    }

    private nonisolated static func hasOutputChannels(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
              dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return false
        }
        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawBuffer) == noErr else {
            return false
        }
        let listPtr = rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(listPtr)
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    private nonisolated static func readCFStringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr,
              let cfStr = value?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    private nonisolated static func classifyTransport(deviceID: AudioDeviceID) -> AudioRouteKind {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport) == noErr else {
            return .unknown
        }
        switch transport {
        case kAudioDeviceTransportTypeAirPlay:
            return .airPlay
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return .bluetooth
        case kAudioDeviceTransportTypeUSB:
            return .usb
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return .hdmi
        case kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeAggregate:
            return .local
        default:
            return .unknown
        }
    }
}

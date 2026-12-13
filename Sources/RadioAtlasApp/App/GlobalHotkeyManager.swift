import Foundation
import Carbon.HIToolbox

public enum GlobalHotkeyAction: UInt32, CaseIterable, Sendable, Identifiable {
    case togglePlayPause = 1
    case stop = 2
    case nextStation = 3
    case previousStation = 4
    case tuneRandom = 5
    case toggleWindow = 6

    public var id: UInt32 { rawValue }

    public var shortcutLabel: String {
        switch self {
        case .togglePlayPause: return "⌃⌥Space"
        case .stop: return "⌃⌥S"
        case .nextStation: return "⌃⌥→"
        case .previousStation: return "⌃⌥←"
        case .tuneRandom: return "⌃⌥R"
        case .toggleWindow: return "⌃⌥G"
        }
    }

    public var descriptionText: String {
        switch self {
        case .togglePlayPause: return "Play, pause, or resume last station"
        case .stop: return "Stop playback"
        case .nextStation: return "Next station"
        case .previousStation: return "Previous station"
        case .tuneRandom: return "Tune random station"
        case .toggleWindow: return "Show or hide Radio Atlas"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .togglePlayPause: return UInt32(kVK_Space)
        case .stop: return UInt32(kVK_ANSI_S)
        case .nextStation: return UInt32(kVK_RightArrow)
        case .previousStation: return UInt32(kVK_LeftArrow)
        case .tuneRandom: return UInt32(kVK_ANSI_R)
        case .toggleWindow: return UInt32(kVK_ANSI_G)
        }
    }

    var modifiers: UInt32 {
        UInt32(controlKey | optionKey)
    }
}

/// Registers system-wide macOS hotkeys via Carbon RegisterEventHotKey (requires zero Accessibility permissions).
@MainActor
public final class GlobalHotkeyManager {
    private static let signature: OSType = 0x5241544C // 'RATL'

    public var onAction: (@MainActor (GlobalHotkeyAction) -> Void)?
    public private(set) var isEnabled: Bool = false

    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    nonisolated(unsafe) private var registeredHotKeys: [EventHotKeyRef] = []

    public init() {}

    deinit {
        unregisterAllUnsafe()
    }

    public func setEnabled(_ enabled: Bool) {
        if enabled == isEnabled { return }
        if enabled {
            registerAll()
        } else {
            unregisterAll()
        }
    }

    public func registerAll() {
        unregisterAll()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let eventRef, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr,
                      hotKeyID.signature == GlobalHotkeyManager.signature,
                      let action = GlobalHotkeyAction(rawValue: hotKeyID.id) else {
                    return noErr
                }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.onAction?(action)
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
        guard installStatus == noErr else { return }

        for action in GlobalHotkeyAction.allCases {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            let regStatus = RegisterEventHotKey(
                action.keyCode,
                action.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if regStatus == noErr, let ref {
                registeredHotKeys.append(ref)
            }
        }
        isEnabled = true
    }

    public func unregisterAll() {
        unregisterAllUnsafe()
        isEnabled = false
    }

    private nonisolated func unregisterAllUnsafe() {
        for ref in registeredHotKeys {
            UnregisterEventHotKey(ref)
        }
        registeredHotKeys.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}

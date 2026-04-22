import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

final class EventTapHoldShortcutMonitor: NSObject, HoldShortcutMonitor, @unchecked Sendable {
    var selectedKey: HoldKey
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onFailure: ((String) -> Void)?

    private var eventTap: CFMachPort?
    private var eventTapRunLoopSource: CFRunLoopSource?
    private var pressedKeyCodes: Set<UInt16> = []
    private var pressedModifierKeyCodes: Set<UInt16> = []

    private(set) var isKeyHeld = false

    init(selectedKey: HoldKey) {
        self.selectedKey = selectedKey
    }

    func start() throws {
        self.stop()

        if let validationError = self.selectedKey.validationError {
            throw SessionError.message(validationError.localizedDescription)
        }

        guard CGPreflightListenEventAccess() else {
            throw SessionError.message("Input Monitoring permission is required for global shortcuts.")
        }

        let eventMask = [
            CGEventType.flagsChanged,
            CGEventType.keyDown,
            CGEventType.keyUp,
        ].reduce(CGEventMask(0)) { partialResult, eventType in
            partialResult | (CGEventMask(1) << eventType.rawValue)
        }

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }

            let monitor = Unmanaged<EventTapHoldShortcutMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            return monitor.handleTap(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            throw SessionError.message("Vodex could not start its global shortcut monitor. Reopen the app after granting Input Monitoring.")
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            throw SessionError.message("Vodex could not attach its global shortcut monitor.")
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.eventTapRunLoopSource = source
    }

    func stop() {
        self.isKeyHeld = false
        self.pressedKeyCodes.removeAll()
        self.pressedModifierKeyCodes.removeAll()

        if let source = self.eventTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        self.eventTapRunLoopSource = nil

        if let tap = self.eventTap {
            CFMachPortInvalidate(tap)
        }
        self.eventTap = nil
    }

    private func handleTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            self.resetPressedState(notifyRelease: true)
            if let eventTap = self.eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return Unmanaged.passUnretained(event)

        case .flagsChanged, .keyDown, .keyUp:
            guard let nsEvent = NSEvent(cgEvent: event) else {
                return Unmanaged.passUnretained(event)
            }

            let shouldConsume = self.processEvent(type: type, event: nsEvent)
            return shouldConsume ? nil : Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func processEvent(type: CGEventType, event: NSEvent) -> Bool {
        let consumeBefore = self.shouldConsume(
            type: type,
            keyCode: event.keyCode,
            pressedKeyCodes: self.pressedKeyCodes,
            pressedModifierKeyCodes: self.pressedModifierKeyCodes
        )

        switch type {
        case .flagsChanged:
            guard HoldKey.modifierKeyCodes.contains(event.keyCode),
                  let isDown = ModifierKeyEventState.isKeyDown(for: event) else {
                return consumeBefore
            }
            if isDown {
                self.pressedModifierKeyCodes.insert(event.keyCode)
            } else {
                self.pressedModifierKeyCodes.remove(event.keyCode)
            }

        case .keyDown:
            self.pressedKeyCodes.insert(event.keyCode)
            self.pressedModifierKeyCodes = ModifierKeyEventState.pressedModifierKeyCodes(for: event)

        case .keyUp:
            self.pressedKeyCodes.remove(event.keyCode)
            self.pressedModifierKeyCodes = ModifierKeyEventState.pressedModifierKeyCodes(for: event)

        default:
            break
        }

        let consumeAfter = self.shouldConsume(
            type: type,
            keyCode: event.keyCode,
            pressedKeyCodes: self.pressedKeyCodes,
            pressedModifierKeyCodes: self.pressedModifierKeyCodes
        )

        self.updateActiveState()
        return consumeBefore || consumeAfter
    }

    private func shouldConsume(
        type: CGEventType,
        keyCode: UInt16,
        pressedKeyCodes: Set<UInt16>,
        pressedModifierKeyCodes: Set<UInt16>
    ) -> Bool {
        guard self.selectedKey.isActive(
            pressedKeyCodes: pressedKeyCodes,
            pressedModifierKeyCodes: pressedModifierKeyCodes
        ) else {
            return false
        }

        switch type {
        case .keyDown, .keyUp:
            return self.selectedKey.kind == .key && self.selectedKey.keyCode == keyCode
        case .flagsChanged:
            return self.selectedKey.relevantModifierEvent(for: keyCode)
        default:
            return false
        }
    }

    private func updateActiveState() {
        let isActive = self.selectedKey.isActive(
            pressedKeyCodes: self.pressedKeyCodes,
            pressedModifierKeyCodes: self.pressedModifierKeyCodes
        )

        if !self.isKeyHeld && isActive {
            self.isKeyHeld = true
            let onPress = self.onPress
            DispatchQueue.main.async {
                onPress?()
            }
        } else if self.isKeyHeld && !isActive {
            self.isKeyHeld = false
            let onRelease = self.onRelease
            DispatchQueue.main.async {
                onRelease?()
            }
        }
    }

    private func resetPressedState(notifyRelease: Bool) {
        let shouldNotifyRelease = notifyRelease && self.isKeyHeld
        self.isKeyHeld = false
        self.pressedKeyCodes.removeAll()
        self.pressedModifierKeyCodes.removeAll()

        if shouldNotifyRelease {
            let onRelease = self.onRelease
            DispatchQueue.main.async {
                onRelease?()
            }
        }
    }
}

private enum ModifierKeyEventState {
    static func isKeyDown(for event: NSEvent) -> Bool? {
        guard let mappedFlag = self.mappedFlag(for: event.keyCode) else {
            return nil
        }
        return event.modifierFlags.contains(mappedFlag)
    }

    static func pressedModifierKeyCodes(for event: NSEvent) -> Set<UInt16> {
        HoldKey.modifierKeyCodes.filter { keyCode in
            guard let mappedFlag = self.mappedFlag(for: keyCode) else {
                return false
            }
            return event.modifierFlags.contains(mappedFlag)
        }
    }

    private static func mappedFlag(for keyCode: UInt16) -> NSEvent.ModifierFlags? {
        switch keyCode {
        case UInt16(kVK_RightCommand):
            .rightCommand
        case UInt16(kVK_Command):
            .leftCommand
        case UInt16(kVK_Shift):
            .leftShift
        case UInt16(kVK_Option):
            .leftOption
        case UInt16(kVK_Control):
            .leftControl
        case UInt16(kVK_RightShift):
            .rightShift
        case UInt16(kVK_RightOption):
            .rightOption
        case UInt16(kVK_RightControl):
            .rightControl
        case UInt16(kVK_Function):
            .function
        default:
            nil
        }
    }
}

private extension NSEvent.ModifierFlags {
    static let leftControl = Self(rawValue: UInt(NX_DEVICELCTLKEYMASK))
    static let leftShift = Self(rawValue: UInt(NX_DEVICELSHIFTKEYMASK))
    static let rightShift = Self(rawValue: UInt(NX_DEVICERSHIFTKEYMASK))
    static let leftCommand = Self(rawValue: UInt(NX_DEVICELCMDKEYMASK))
    static let rightCommand = Self(rawValue: UInt(NX_DEVICERCMDKEYMASK))
    static let leftOption = Self(rawValue: UInt(NX_DEVICELALTKEYMASK))
    static let rightOption = Self(rawValue: UInt(NX_DEVICERALTKEYMASK))
    static let rightControl = Self(rawValue: UInt(NX_DEVICERCTLKEYMASK))
}

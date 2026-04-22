import AppKit
import Carbon
import Foundation

struct HoldModifiers: OptionSet, Hashable, Codable {
    let rawValue: Int

    static let command = HoldModifiers(rawValue: 1 << 0)
    static let control = HoldModifiers(rawValue: 1 << 1)
    static let option = HoldModifiers(rawValue: 1 << 2)
    static let shift = HoldModifiers(rawValue: 1 << 3)
    static let function = HoldModifiers(rawValue: 1 << 4)

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(Int.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self.rawValue)
    }
}

enum HoldKeyKind: String, Codable {
    case key
    case modifierKey
}

enum HoldKeyPreset: String, CaseIterable, Codable, Identifiable {
    case fnKey
    case rightOption

    var id: String { self.rawValue }

    var title: String {
        switch self {
        case .fnKey:
            "Fn Key"
        case .rightOption:
            "Right Option Key"
        }
    }
}

struct HoldKey: Codable, Hashable, Identifiable {
    let keyCode: UInt16
    let keyDisplay: String
    let modifiers: HoldModifiers
    let kind: HoldKeyKind
    let preset: HoldKeyPreset?
    let exactModifierKeyCodes: Set<UInt16>?

    private enum CodingKeys: String, CodingKey {
        case keyCode
        case keyDisplay
        case modifiers
        case kind
        case preset
        case exactModifierKeyCodes
        case carbonModifiers
    }

    var id: String {
        let exactModifierID = Self.orderedExactModifierKeyCodes(self.exactModifierKeyCodes ?? [])
            .map(String.init)
            .joined(separator: ",")
        return "\(self.kind.rawValue):\(self.keyCode):\(self.modifiers.rawValue):\(self.preset?.rawValue ?? "custom"):\(exactModifierID)"
    }

    var displayName: String {
        self.displayTokens.joined(separator: " + ")
    }

    var displayTokens: [String] {
        self.modifierDisplayNames + [self.primaryDisplayName]
    }

    var isCustom: Bool {
        self.preset == nil
    }

    var usesFnKey: Bool {
        self.keyCode == UInt16(kVK_Function) || self.modifiers.contains(.function)
    }

    var validationError: ShortcutValidationError? {
        guard !self.keyDisplay.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unsupportedKey
        }

        switch self.kind {
        case .modifierKey:
            return nil
        case .key:
            if self.modifiers.isEmpty && Self.unsafeBareKeyCodes.contains(self.keyCode) {
                return .typingKeyWithoutModifier
            }
            return nil
        }
    }

    static let fnShortcut = HoldKey(
        keyCode: UInt16(kVK_Function),
        keyDisplay: "Fn",
        modifiers: [],
        kind: .modifierKey,
        preset: .fnKey,
        exactModifierKeyCodes: [UInt16(kVK_Function)]
    )

    static let rightOptionShortcut = HoldKey(
        keyCode: UInt16(kVK_RightOption),
        keyDisplay: "Right Option",
        modifiers: [],
        kind: .modifierKey,
        preset: .rightOption,
        exactModifierKeyCodes: [UInt16(kVK_RightOption)]
    )

    static let defaultShortcut = HoldKey.rightOptionShortcut

    static let defaultCustomShortcut = HoldKey(
        keyCode: UInt16(kVK_Space),
        keyDisplay: "Space",
        modifiers: [.control, .option],
        kind: .key,
        preset: nil,
        exactModifierKeyCodes: nil
    )

    init(
        keyCode: UInt16,
        keyDisplay: String,
        modifiers: HoldModifiers,
        kind: HoldKeyKind,
        preset: HoldKeyPreset?,
        exactModifierKeyCodes: Set<UInt16>? = nil
    ) {
        self.keyCode = keyCode
        self.keyDisplay = keyDisplay
        self.modifiers = modifiers
        self.kind = kind
        self.preset = preset
        self.exactModifierKeyCodes = Self.normalizedExactModifierKeyCodes(exactModifierKeyCodes)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.keyCode = try container.decode(UInt16.self, forKey: .keyCode)
        self.keyDisplay = try container.decode(String.self, forKey: .keyDisplay)

        if let modifiers = try container.decodeIfPresent(HoldModifiers.self, forKey: .modifiers) {
            self.modifiers = modifiers
            self.kind = try container.decodeIfPresent(HoldKeyKind.self, forKey: .kind) ?? .key
            self.preset = try container.decodeIfPresent(HoldKeyPreset.self, forKey: .preset)
            self.exactModifierKeyCodes = Self.normalizedExactModifierKeyCodes(
                try container.decodeIfPresent(Set<UInt16>.self, forKey: .exactModifierKeyCodes)
            )
            return
        }

        let carbonModifiers = try container.decode(UInt32.self, forKey: .carbonModifiers)
        self.modifiers = Self.legacyModifiers(from: carbonModifiers)
        self.kind = .key
        self.preset = nil
        self.exactModifierKeyCodes = nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.keyCode, forKey: .keyCode)
        try container.encode(self.keyDisplay, forKey: .keyDisplay)
        try container.encode(self.modifiers, forKey: .modifiers)
        try container.encode(self.kind, forKey: .kind)
        try container.encodeIfPresent(self.preset, forKey: .preset)
        try container.encodeIfPresent(self.exactModifierKeyCodes, forKey: .exactModifierKeyCodes)
    }

    static func make(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) throws -> HoldKey {
        guard !Self.modifierKeyCodes.contains(keyCode),
              let keyDisplay = Self.displayLabel(for: keyCode) else {
            throw ShortcutValidationError.unsupportedKey
        }

        let shortcut = HoldKey(
            keyCode: keyCode,
            keyDisplay: keyDisplay,
            modifiers: HoldModifiers(eventFlags: modifiers),
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: nil
        )

        if let validationError = shortcut.validationError {
            throw validationError
        }
        return shortcut
    }

    static func make(from event: NSEvent) throws -> HoldKey {
        guard !event.isARepeat,
              !Self.modifierKeyCodes.contains(event.keyCode),
              let keyDisplay = Self.displayLabel(for: event.keyCode, event: event) else {
            throw ShortcutValidationError.unsupportedKey
        }

        let shortcut = HoldKey(
            keyCode: event.keyCode,
            keyDisplay: keyDisplay,
            modifiers: HoldModifiers(eventFlags: event.modifierFlags),
            kind: .key,
            preset: nil,
            exactModifierKeyCodes: Self.pressedModifierKeyCodes(for: event)
        )

        if let validationError = shortcut.validationError {
            throw validationError
        }
        return shortcut
    }

    static func previewModifierDisplayTokens(for pressedModifierKeyCodes: Set<UInt16>) -> [String] {
        let orderedKeyCodes = Self.orderedExactModifierKeyCodes(pressedModifierKeyCodes)
        if !orderedKeyCodes.isEmpty {
            return orderedKeyCodes.compactMap { Self.exactModifierDisplayLabel(for: $0) }
        }
        return Self.modifiers(for: pressedModifierKeyCodes).orderedDisplayNames
    }

    static func previewDisplayTokens(
        for event: NSEvent,
        pressedModifierKeyCodes: Set<UInt16>
    ) -> [String]? {
        guard !Self.modifierKeyCodes.contains(event.keyCode),
              let keyDisplay = Self.displayLabel(for: event.keyCode, event: event) else {
            return nil
        }
        return Self.previewModifierDisplayTokens(for: pressedModifierKeyCodes) + [keyDisplay]
    }

    static func legacyValue(for rawValue: String) -> HoldKey? {
        switch rawValue {
        case "controlOptionSpace":
            HoldKey.defaultCustomShortcut
        case "commandShiftSpace":
            HoldKey(
                keyCode: UInt16(kVK_Space),
                keyDisplay: "Space",
                modifiers: [.command, .shift],
                kind: .key,
                preset: nil,
                exactModifierKeyCodes: nil
            )
        case "controlOptionCommandSpace":
            HoldKey(
                keyCode: UInt16(kVK_Space),
                keyDisplay: "Space",
                modifiers: [.command, .control, .option],
                kind: .key,
                preset: nil,
                exactModifierKeyCodes: nil
            )
        default:
            nil
        }
    }

    func isActive(
        pressedKeyCodes: Set<UInt16>,
        pressedModifierKeyCodes: Set<UInt16>
    ) -> Bool {
        let currentModifiers = Self.modifiers(for: pressedModifierKeyCodes)
        guard currentModifiers.isSuperset(of: self.modifiers) else {
            return false
        }

        if let exactModifierKeyCodes = self.exactModifierKeyCodes,
           !Self.exactModifierKeyCodesMatch(
            pressedModifierKeyCodes,
            exactModifierKeyCodes: exactModifierKeyCodes
           ) {
            return false
        }

        switch self.kind {
        case .key:
            return pressedKeyCodes.contains(self.keyCode)
        case .modifierKey:
            return pressedModifierKeyCodes.contains(self.keyCode)
        }
    }

    func relevantModifierEvent(for keyCode: UInt16) -> Bool {
        if self.keyCode == keyCode {
            return true
        }

        if self.exactModifierKeyCodes != nil {
            return Self.modifierKeyCodes.contains(keyCode)
        }

        return Self.modifierKeyCodes.contains(keyCode)
            && Self.logicalModifier(forKeyCode: keyCode).map(self.modifiers.contains) == true
    }

    private var primaryDisplayName: String {
        if self.kind == .modifierKey,
           let exactDisplayLabel = Self.exactModifierDisplayLabel(for: self.keyCode) {
            return exactDisplayLabel
        }
        return self.keyDisplay
    }

    private var modifierDisplayNames: [String] {
        guard let exactModifierKeyCodes = self.displayedExactModifierKeyCodes,
              !exactModifierKeyCodes.isEmpty else {
            return self.modifiers.orderedDisplayNames
        }

        return Self.orderedExactModifierKeyCodes(exactModifierKeyCodes).compactMap {
            Self.exactModifierDisplayLabel(for: $0)
        }
    }

    private var displayedExactModifierKeyCodes: Set<UInt16>? {
        guard let exactModifierKeyCodes = self.exactModifierKeyCodes else { return nil }
        if self.kind == .modifierKey {
            return Self.normalizedExactModifierKeyCodes(exactModifierKeyCodes.subtracting([self.keyCode]))
        }
        return Self.normalizedExactModifierKeyCodes(exactModifierKeyCodes)
    }

    static let modifierKeyCodes: Set<UInt16> = [
        UInt16(kVK_RightCommand),
        UInt16(kVK_Command),
        UInt16(kVK_Shift),
        UInt16(kVK_Option),
        UInt16(kVK_Control),
        UInt16(kVK_RightShift),
        UInt16(kVK_RightOption),
        UInt16(kVK_RightControl),
        UInt16(kVK_Function),
    ]

    private static let modifierDisplayOrder: [UInt16] = [
        UInt16(kVK_Command),
        UInt16(kVK_RightCommand),
        UInt16(kVK_Control),
        UInt16(kVK_RightControl),
        UInt16(kVK_Option),
        UInt16(kVK_RightOption),
        UInt16(kVK_Shift),
        UInt16(kVK_RightShift),
        UInt16(kVK_Function),
    ]

    private static let unsafeBareKeyCodes: Set<UInt16> = [
        UInt16(kVK_ANSI_A),
        UInt16(kVK_ANSI_B),
        UInt16(kVK_ANSI_C),
        UInt16(kVK_ANSI_D),
        UInt16(kVK_ANSI_E),
        UInt16(kVK_ANSI_F),
        UInt16(kVK_ANSI_G),
        UInt16(kVK_ANSI_H),
        UInt16(kVK_ANSI_I),
        UInt16(kVK_ANSI_J),
        UInt16(kVK_ANSI_K),
        UInt16(kVK_ANSI_L),
        UInt16(kVK_ANSI_M),
        UInt16(kVK_ANSI_N),
        UInt16(kVK_ANSI_O),
        UInt16(kVK_ANSI_P),
        UInt16(kVK_ANSI_Q),
        UInt16(kVK_ANSI_R),
        UInt16(kVK_ANSI_S),
        UInt16(kVK_ANSI_T),
        UInt16(kVK_ANSI_U),
        UInt16(kVK_ANSI_V),
        UInt16(kVK_ANSI_W),
        UInt16(kVK_ANSI_X),
        UInt16(kVK_ANSI_Y),
        UInt16(kVK_ANSI_Z),
        UInt16(kVK_ANSI_0),
        UInt16(kVK_ANSI_1),
        UInt16(kVK_ANSI_2),
        UInt16(kVK_ANSI_3),
        UInt16(kVK_ANSI_4),
        UInt16(kVK_ANSI_5),
        UInt16(kVK_ANSI_6),
        UInt16(kVK_ANSI_7),
        UInt16(kVK_ANSI_8),
        UInt16(kVK_ANSI_9),
        UInt16(kVK_ANSI_Minus),
        UInt16(kVK_ANSI_Equal),
        UInt16(kVK_ANSI_LeftBracket),
        UInt16(kVK_ANSI_RightBracket),
        UInt16(kVK_ANSI_Backslash),
        UInt16(kVK_ANSI_Semicolon),
        UInt16(kVK_ANSI_Quote),
        UInt16(kVK_ANSI_Comma),
        UInt16(kVK_ANSI_Period),
        UInt16(kVK_ANSI_Slash),
        UInt16(kVK_ANSI_Grave),
        UInt16(kVK_ANSI_Keypad0),
        UInt16(kVK_ANSI_Keypad1),
        UInt16(kVK_ANSI_Keypad2),
        UInt16(kVK_ANSI_Keypad3),
        UInt16(kVK_ANSI_Keypad4),
        UInt16(kVK_ANSI_Keypad5),
        UInt16(kVK_ANSI_Keypad6),
        UInt16(kVK_ANSI_Keypad7),
        UInt16(kVK_ANSI_Keypad8),
        UInt16(kVK_ANSI_Keypad9),
        UInt16(kVK_ANSI_KeypadDecimal),
        UInt16(kVK_ANSI_KeypadPlus),
        UInt16(kVK_ANSI_KeypadMinus),
        UInt16(kVK_ANSI_KeypadMultiply),
        UInt16(kVK_ANSI_KeypadDivide),
        UInt16(kVK_ANSI_KeypadEquals),
        UInt16(kVK_ANSI_KeypadEnter),
        UInt16(kVK_Space),
        UInt16(kVK_Tab),
        UInt16(kVK_Return),
        UInt16(kVK_Delete),
        UInt16(kVK_ForwardDelete),
    ]

    static func logicalModifier(forKeyCode keyCode: UInt16) -> HoldModifiers? {
        switch keyCode {
        case UInt16(kVK_Command), UInt16(kVK_RightCommand):
            .command
        case UInt16(kVK_Control), UInt16(kVK_RightControl):
            .control
        case UInt16(kVK_Option), UInt16(kVK_RightOption):
            .option
        case UInt16(kVK_Shift), UInt16(kVK_RightShift):
            .shift
        case UInt16(kVK_Function):
            .function
        default:
            nil
        }
    }

    static func modifiers(for pressedModifierKeyCodes: Set<UInt16>) -> HoldModifiers {
        var modifiers: HoldModifiers = []
        for keyCode in pressedModifierKeyCodes {
            if let modifier = Self.logicalModifier(forKeyCode: keyCode) {
                modifiers.insert(modifier)
            }
        }
        return modifiers
    }

    static func updatedPressedModifierKeyCodes(
        _ current: Set<UInt16>,
        with event: NSEvent
    ) -> Set<UInt16> {
        guard Self.modifierKeyCodes.contains(event.keyCode),
              let mappedFlag = Self.mappedModifierFlag(for: event.keyCode) else {
            return current
        }

        var updated = current
        if event.modifierFlags.contains(mappedFlag) {
            updated.insert(event.keyCode)
        } else {
            updated.remove(event.keyCode)
        }
        return updated
    }

    static func displayLabel(for keyCode: UInt16, event: NSEvent? = nil) -> String? {
        if let specialKeyName = Self.keyCodeDisplayNames[keyCode] {
            return specialKeyName
        }

        guard let event else { return nil }
        let candidate = event.charactersIgnoringModifiers ?? ""
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count == 1 ? trimmed.uppercased() : trimmed
    }

    static func normalizedExactModifierKeyCodes(_ exactModifierKeyCodes: Set<UInt16>?) -> Set<UInt16>? {
        guard let exactModifierKeyCodes else { return nil }
        let normalized = exactModifierKeyCodes.filter { Self.modifierKeyCodes.contains($0) }
        return normalized.isEmpty ? nil : normalized
    }

    static func orderedExactModifierKeyCodes(_ exactModifierKeyCodes: Set<UInt16>) -> [UInt16] {
        Self.modifierDisplayOrder.filter(exactModifierKeyCodes.contains)
    }

    static func exactModifierKeyCodesMatch(
        _ pressedModifierKeyCodes: Set<UInt16>,
        exactModifierKeyCodes: Set<UInt16>
    ) -> Bool {
        let normalizedExactModifierKeyCodes = Self.normalizedExactModifierKeyCodes(exactModifierKeyCodes) ?? []

        for spec in Self.modifierKeyCodeMatchSpecs {
            let exactKeyCodes = normalizedExactModifierKeyCodes.intersection(spec.keyCodes)
            let pressedKeyCodes = pressedModifierKeyCodes.intersection(spec.keyCodes)

            if exactKeyCodes.isEmpty {
                if !pressedKeyCodes.isEmpty {
                    return false
                }
                continue
            }

            if exactKeyCodes.count == spec.keyCodes.count {
                guard !pressedKeyCodes.isEmpty,
                      pressedKeyCodes.isSubset(of: exactKeyCodes) else {
                    return false
                }
            } else if pressedKeyCodes != exactKeyCodes {
                return false
            }
        }

        return true
    }

    private static func exactModifierDisplayLabel(for keyCode: UInt16) -> String? {
        switch keyCode {
        case UInt16(kVK_Command):
            "Command"
        case UInt16(kVK_RightCommand):
            "Right Command"
        case UInt16(kVK_Control):
            "Control"
        case UInt16(kVK_RightControl):
            "Right Control"
        case UInt16(kVK_Option):
            "Option"
        case UInt16(kVK_RightOption):
            "Right Option"
        case UInt16(kVK_Shift):
            "Shift"
        case UInt16(kVK_RightShift):
            "Right Shift"
        case UInt16(kVK_Function):
            "Fn"
        default:
            nil
        }
    }

    private static func legacyModifiers(from carbonModifiers: UInt32) -> HoldModifiers {
        var modifiers: HoldModifiers = []
        if (carbonModifiers & UInt32(cmdKey)) != 0 {
            modifiers.insert(.command)
        }
        if (carbonModifiers & UInt32(controlKey)) != 0 {
            modifiers.insert(.control)
        }
        if (carbonModifiers & UInt32(optionKey)) != 0 {
            modifiers.insert(.option)
        }
        if (carbonModifiers & UInt32(shiftKey)) != 0 {
            modifiers.insert(.shift)
        }
        return modifiers
    }

    private static func pressedModifierKeyCodes(for event: NSEvent) -> Set<UInt16> {
        Self.modifierKeyCodes.filter { keyCode in
            guard let mappedFlag = Self.mappedModifierFlag(for: keyCode) else {
                return false
            }
            return event.modifierFlags.contains(mappedFlag)
        }
    }

    private static func mappedModifierFlag(for keyCode: UInt16) -> NSEvent.ModifierFlags? {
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

    private static let modifierKeyCodeMatchSpecs: [(keyCodes: Set<UInt16>, logicalModifier: HoldModifiers)] = [
        ([UInt16(kVK_Command), UInt16(kVK_RightCommand)], .command),
        ([UInt16(kVK_Control), UInt16(kVK_RightControl)], .control),
        ([UInt16(kVK_Option), UInt16(kVK_RightOption)], .option),
        ([UInt16(kVK_Shift), UInt16(kVK_RightShift)], .shift),
        ([UInt16(kVK_Function)], .function),
    ]

    private static let keyCodeDisplayNames: [UInt16: String] = [
        UInt16(kVK_ANSI_A): "A",
        UInt16(kVK_ANSI_B): "B",
        UInt16(kVK_ANSI_C): "C",
        UInt16(kVK_ANSI_D): "D",
        UInt16(kVK_ANSI_E): "E",
        UInt16(kVK_ANSI_F): "F",
        UInt16(kVK_ANSI_G): "G",
        UInt16(kVK_ANSI_H): "H",
        UInt16(kVK_ANSI_I): "I",
        UInt16(kVK_ANSI_J): "J",
        UInt16(kVK_ANSI_K): "K",
        UInt16(kVK_ANSI_L): "L",
        UInt16(kVK_ANSI_M): "M",
        UInt16(kVK_ANSI_N): "N",
        UInt16(kVK_ANSI_O): "O",
        UInt16(kVK_ANSI_P): "P",
        UInt16(kVK_ANSI_Q): "Q",
        UInt16(kVK_ANSI_R): "R",
        UInt16(kVK_ANSI_S): "S",
        UInt16(kVK_ANSI_T): "T",
        UInt16(kVK_ANSI_U): "U",
        UInt16(kVK_ANSI_V): "V",
        UInt16(kVK_ANSI_W): "W",
        UInt16(kVK_ANSI_X): "X",
        UInt16(kVK_ANSI_Y): "Y",
        UInt16(kVK_ANSI_Z): "Z",
        UInt16(kVK_ANSI_0): "0",
        UInt16(kVK_ANSI_1): "1",
        UInt16(kVK_ANSI_2): "2",
        UInt16(kVK_ANSI_3): "3",
        UInt16(kVK_ANSI_4): "4",
        UInt16(kVK_ANSI_5): "5",
        UInt16(kVK_ANSI_6): "6",
        UInt16(kVK_ANSI_7): "7",
        UInt16(kVK_ANSI_8): "8",
        UInt16(kVK_ANSI_9): "9",
        UInt16(kVK_ANSI_Minus): "-",
        UInt16(kVK_ANSI_Equal): "=",
        UInt16(kVK_ANSI_LeftBracket): "[",
        UInt16(kVK_ANSI_RightBracket): "]",
        UInt16(kVK_ANSI_Backslash): "\\",
        UInt16(kVK_ANSI_Semicolon): ";",
        UInt16(kVK_ANSI_Quote): "'",
        UInt16(kVK_ANSI_Comma): ",",
        UInt16(kVK_ANSI_Period): ".",
        UInt16(kVK_ANSI_Slash): "/",
        UInt16(kVK_ANSI_Grave): "`",
        UInt16(kVK_Space): "Space",
        UInt16(kVK_Tab): "Tab",
        UInt16(kVK_Return): "Return",
        UInt16(kVK_Escape): "Escape",
        UInt16(kVK_Delete): "Delete",
        UInt16(kVK_ForwardDelete): "Forward Delete",
        UInt16(kVK_Home): "Home",
        UInt16(kVK_End): "End",
        UInt16(kVK_PageUp): "Page Up",
        UInt16(kVK_PageDown): "Page Down",
        UInt16(kVK_Help): "Help",
        UInt16(kVK_LeftArrow): "Left Arrow",
        UInt16(kVK_RightArrow): "Right Arrow",
        UInt16(kVK_UpArrow): "Up Arrow",
        UInt16(kVK_DownArrow): "Down Arrow",
        UInt16(kVK_F1): "F1",
        UInt16(kVK_F2): "F2",
        UInt16(kVK_F3): "F3",
        UInt16(kVK_F4): "F4",
        UInt16(kVK_F5): "F5",
        UInt16(kVK_F6): "F6",
        UInt16(kVK_F7): "F7",
        UInt16(kVK_F8): "F8",
        UInt16(kVK_F9): "F9",
        UInt16(kVK_F10): "F10",
        UInt16(kVK_F11): "F11",
        UInt16(kVK_F12): "F12",
        UInt16(kVK_F13): "F13",
        UInt16(kVK_F14): "F14",
        UInt16(kVK_F15): "F15",
        UInt16(kVK_F16): "F16",
        UInt16(kVK_F17): "F17",
        UInt16(kVK_F18): "F18",
        UInt16(kVK_F19): "F19",
        UInt16(kVK_F20): "F20",
        UInt16(kVK_ANSI_Keypad0): "Keypad 0",
        UInt16(kVK_ANSI_Keypad1): "Keypad 1",
        UInt16(kVK_ANSI_Keypad2): "Keypad 2",
        UInt16(kVK_ANSI_Keypad3): "Keypad 3",
        UInt16(kVK_ANSI_Keypad4): "Keypad 4",
        UInt16(kVK_ANSI_Keypad5): "Keypad 5",
        UInt16(kVK_ANSI_Keypad6): "Keypad 6",
        UInt16(kVK_ANSI_Keypad7): "Keypad 7",
        UInt16(kVK_ANSI_Keypad8): "Keypad 8",
        UInt16(kVK_ANSI_Keypad9): "Keypad 9",
        UInt16(kVK_ANSI_KeypadDecimal): "Keypad .",
        UInt16(kVK_ANSI_KeypadPlus): "Keypad +",
        UInt16(kVK_ANSI_KeypadMinus): "Keypad -",
        UInt16(kVK_ANSI_KeypadMultiply): "Keypad *",
        UInt16(kVK_ANSI_KeypadDivide): "Keypad /",
        UInt16(kVK_ANSI_KeypadEquals): "Keypad =",
        UInt16(kVK_ANSI_KeypadEnter): "Keypad Enter",
        UInt16(kVK_ANSI_KeypadClear): "Keypad Clear",
        UInt16(kVK_Function): "Fn",
        UInt16(kVK_RightOption): "Right Option",
    ]
}

extension HoldKey {
    enum ShortcutValidationError: LocalizedError, Equatable {
        case typingKeyWithoutModifier
        case unsupportedKey

        var errorDescription: String? {
            switch self {
            case .typingKeyWithoutModifier:
                "Use a modifier combo or a standalone non-typing key. Bare typing keys like letters, numbers, and Space are blocked."
            case .unsupportedKey:
                "That key is not supported for global shortcuts."
            }
        }
    }
}

private extension HoldModifiers {
    var orderedDisplayNames: [String] {
        var names: [String] = []
        if self.contains(.command) { names.append("Command") }
        if self.contains(.control) { names.append("Control") }
        if self.contains(.option) { names.append("Option") }
        if self.contains(.shift) { names.append("Shift") }
        if self.contains(.function) { names.append("Fn") }
        return names
    }

    init(eventFlags: NSEvent.ModifierFlags) {
        var modifiers: HoldModifiers = []
        if eventFlags.contains(.command) { modifiers.insert(.command) }
        if eventFlags.contains(.control) { modifiers.insert(.control) }
        if eventFlags.contains(.option) { modifiers.insert(.option) }
        if eventFlags.contains(.shift) { modifiers.insert(.shift) }
        if eventFlags.contains(.function) { modifiers.insert(.function) }
        self = modifiers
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

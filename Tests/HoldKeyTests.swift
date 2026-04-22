import AppKit
import Carbon
import XCTest

@testable import Vodex

@MainActor
final class HoldKeyTests: XCTestCase {
    func testBareLetterShortcutIsRejected() {
        XCTAssertThrowsError(try HoldKey.make(keyCode: UInt16(kVK_ANSI_K), modifiers: [])) { error in
            XCTAssertEqual(error as? HoldKey.ShortcutValidationError, .typingKeyWithoutModifier)
        }
    }

    func testShiftShortcutIsAccepted() throws {
        let shortcut = try HoldKey.make(keyCode: UInt16(kVK_ANSI_K), modifiers: [.shift])

        XCTAssertEqual(shortcut.displayName, "Shift + K")
        XCTAssertNil(shortcut.validationError)
    }

    func testBareFunctionKeyIsAccepted() throws {
        let shortcut = try HoldKey.make(keyCode: UInt16(kVK_F5), modifiers: [])

        XCTAssertEqual(shortcut.displayName, "F5")
        XCTAssertNil(shortcut.validationError)
    }

    func testPresetModifierShortcutIsAccepted() {
        XCTAssertEqual(HoldKey.fnShortcut.displayName, "Fn")
        XCTAssertNil(HoldKey.fnShortcut.validationError)
    }

    func testPreferencesMigrateLegacyShortcutValue() {
        let suiteName = "VodexTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set("controlOptionSpace", forKey: "holdKey")

        let preferences = PreferencesStore(defaults: defaults)

        XCTAssertEqual(preferences.holdKey, .defaultCustomShortcut)
    }
}

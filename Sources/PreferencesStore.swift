import Foundation

@MainActor
final class PreferencesStore {
    static let shared = PreferencesStore()

    private enum Keys {
        static let onboardingComplete = "onboardingComplete"
        static let holdKey = "holdKey"
        static let selectedMicrophoneID = "selectedMicrophoneID"
        static let requestedListen = "requestedListenPermission"
        static let requestedPost = "requestedPostPermission"
        static let requestedMicrophone = "requestedMicrophonePermission"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var onboardingComplete: Bool {
        get { self.defaults.bool(forKey: Keys.onboardingComplete) }
        set { self.defaults.set(newValue, forKey: Keys.onboardingComplete) }
    }

    var holdKey: HoldKey {
        get {
            if let data = self.defaults.data(forKey: Keys.holdKey),
               let holdKey = try? JSONDecoder().decode(HoldKey.self, from: data),
               holdKey.validationError == nil
            {
                return holdKey
            }

            if let rawValue = self.defaults.string(forKey: Keys.holdKey),
               let holdKey = HoldKey.legacyValue(for: rawValue)
            {
                return holdKey
            }

            return .defaultShortcut
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                self.defaults.set(data, forKey: Keys.holdKey)
            }
        }
    }

    var selectedMicrophoneID: String? {
        get { self.defaults.string(forKey: Keys.selectedMicrophoneID) }
        set { self.defaults.set(newValue, forKey: Keys.selectedMicrophoneID) }
    }

    var requestedListenPermission: Bool {
        get { self.defaults.bool(forKey: Keys.requestedListen) }
        set { self.defaults.set(newValue, forKey: Keys.requestedListen) }
    }

    var requestedPostPermission: Bool {
        get { self.defaults.bool(forKey: Keys.requestedPost) }
        set { self.defaults.set(newValue, forKey: Keys.requestedPost) }
    }

    var requestedMicrophonePermission: Bool {
        get { self.defaults.bool(forKey: Keys.requestedMicrophone) }
        set { self.defaults.set(newValue, forKey: Keys.requestedMicrophone) }
    }
}

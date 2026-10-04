import AppKit
import AVFoundation
import Speech

/// The four TCC permissions Goo needs, and where to send the user for each.
enum Permission: String, CaseIterable {
    case accessibility
    case microphone
    case speechRecognition
    case screenRecording

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .microphone: return "Microphone"
        case .speechRecognition: return "Speech Recognition"
        case .screenRecording: return "Screen Recording"
        }
    }

    /// Why Goo is asking, in the user's terms.
    var reason: String {
        switch self {
        case .accessibility:
            return "to notice the hotkey and to read the buttons in the app you are using"
        case .microphone:
            return "to hear you"
        case .speechRecognition:
            return "to turn what you say into text, on your Mac"
        case .screenRecording:
            return "to see the screen you are asking about"
        }
    }

    var settingsURL: URL {
        let anchor: String
        switch self {
        case .accessibility: anchor = "Privacy_Accessibility"
        case .microphone: anchor = "Privacy_Microphone"
        case .speechRecognition: anchor = "Privacy_SpeechRecognition"
        case .screenRecording: anchor = "Privacy_ScreenCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    var isGranted: Bool {
        switch self {
        case .accessibility:
            return AXIsProcessTrusted()
        case .microphone:
            return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speechRecognition:
            return SFSpeechRecognizer.authorizationStatus() == .authorized
        case .screenRecording:
            return CGPreflightScreenCaptureAccess()
        }
    }
}

enum Permissions {
    static var missing: [Permission] {
        Permission.allCases.filter { !$0.isGranted }
    }

    /// Triggers each system prompt that can be raised in-process. Accessibility
    /// and screen recording only open their settings pane; macOS will not grant
    /// them without the user acting there.
    static func request(_ permission: Permission, then: (() -> Void)? = nil) {
        switch permission {
        case .accessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
            then?()
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { then?() }
            }
        case .speechRecognition:
            SFSpeechRecognizer.requestAuthorization { _ in
                DispatchQueue.main.async { then?() }
            }
        case .screenRecording:
            // Asking preflight first avoids a redundant prompt when it is already on.
            if !CGPreflightScreenCaptureAccess() {
                CGRequestScreenCaptureAccess()
            }
            then?()
        }
    }

    static func openSettings(for permission: Permission) {
        NSWorkspace.shared.open(permission.settingsURL)
    }
}

import AppKit

enum MusicRoute {
    case unknown, computer, other, unavailable, denied

    static var running: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
    }

    /// Only called from the explicit check button. Never changes Music's selection.
    @MainActor static func inspect() -> Self {
        guard running else { return .unavailable }
        let source = """
        with timeout of 4 seconds
            tell application id "com.apple.Music"
                set devicesNow to current AirPlay devices
                if (count of devicesNow) is 0 then return 0
                repeat with speaker in devicesNow
                    if kind of speaker is not computer then return 2
                end repeat
                return 1
            end tell
        end timeout
        """
        var error: NSDictionary?
        let reply = NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard error == nil, let reply else { return .denied }
        switch reply.int32Value {
        case 1: return .computer
        case 2: return .other
        default: return .unknown
        }
    }
}

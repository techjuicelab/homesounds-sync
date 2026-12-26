import AppKit
import Observation

enum MusicRoute {
    case unknown, computer, other, unavailable, denied

    enum DeviceKind: String {
        case homePod = "HomePod", appleTV = "Apple TV", tv = "TV"
    }

    /// Session only. A fresh check can discover devices without changing the route.
    @MainActor @Observable fileprivate final class Devices {
        var kinds: [String: DeviceKind] = [:]
    }
    @MainActor private static let devices = Devices()
    @MainActor static func kind(for outputID: String) -> DeviceKind? {
        devices.kinds[outputID]
    }

    // OwnTone interprets the AirPlay device address as a hexadecimal integer.
    // Room names and discovery order are not reliable identifiers.
    static func deviceKinds(_ rows: NSAppleEventDescriptor) -> [String: DeviceKind] {
        var kinds: [String: DeviceKind] = [:]
        var ambiguous = Set<String>()
        for index in 0..<rows.numberOfItems {
            guard let row = rows.atIndex(index + 1), row.numberOfItems == 2,
                  let address = row.atIndex(1)?.stringValue,
                  let label = row.atIndex(2)?.stringValue, let kind = DeviceKind(rawValue: label) else { continue }
            let hex = address.filter { $0 != ":" && $0 != "-" }
            guard hex.count == 12, hex.allSatisfy(\.isHexDigit),
                  let number = UInt64(hex, radix: 16), number != 0 else { continue }
            let id = String(number)
            if let previous = kinds[id], previous != kind { ambiguous.insert(id) }
            kinds[id] = kind
        }
        return kinds.filter { !ambiguous.contains($0.key) }
    }

    static var running: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
    }

    /// Only called from the explicit check button. Never changes Music's selection.
    @MainActor static func inspect() -> Self {
        devices.kinds = [:]
        guard running else { return .unavailable }
        let source = """
        with timeout of 4 seconds
            tell application id "com.apple.Music"
                set devicesNow to current AirPlay devices
                set routeCode to 0
                if (count of devicesNow) > 0 then set routeCode to 1
                repeat with speaker in devicesNow
                    if kind of speaker is not computer then
                        set routeCode to 2
                        exit repeat
                    end if
                end repeat
                set deviceRows to {}
                try
                    set deviceInfo to get properties of every AirPlay device
                    repeat with infoRow in deviceInfo
                        try
                            set deviceKind to kind of infoRow
                            set deviceAddress to network address of infoRow
                            if deviceKind is HomePod then set end of deviceRows to {deviceAddress, "HomePod"}
                            if deviceKind is Apple TV then set end of deviceRows to {deviceAddress, "Apple TV"}
                            if deviceKind is TV then set end of deviceRows to {deviceAddress, "TV"}
                        end try
                    end repeat
                end try
                return {routeCode, deviceRows}
            end tell
        end timeout
        """
        var error: NSDictionary?
        let reply = NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard error == nil, let route = reply?.atIndex(1) else { return .denied }
        if let rows = reply?.atIndex(2) { devices.kinds = deviceKinds(rows) }
        switch route.int32Value {
        case 1: return .computer
        case 2: return .other
        default: return .unknown
        }
    }
}

import Foundation

enum AppLanguage: String, CaseIterable {
    case ko, en
    init(_ stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ??
            (Locale.preferredLanguages.first?.hasPrefix("ko") == true ? .ko : .en)
    }
    func callAsFunction(_ korean: String, _ english: String) -> String {
        self == .ko ? korean : english
    }
}

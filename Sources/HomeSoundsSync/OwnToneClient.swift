import Foundation

protocol OwnToneServing: Sendable {
    func outputs() async throws -> [OwnToneClient.Output]
    func setSelected(id: String, on: Bool) async throws
    func setVolume(id: String, volume: Int) async throws
}

/// The same loopback endpoint used by setup.sh. Never follow a redirect from
/// the local control API or reuse cached state when checking speaker selection.
struct OwnToneClient: OwnToneServing {
    private let endpoint = URL(string: "http://127.0.0.1:3689/api/outputs")!
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 5
        session = URLSession(configuration: configuration)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    enum Failure: Error, Equatable {
        case invalidResponse
        case http(Int)
    }

    struct Output: Identifiable, Decodable, Equatable, Sendable {
        let id: String
        let name: String
        let type: String
        let selected: Bool
        let volume: Int
        let needsAuth: Bool
        var isAirPlay: Bool { type.hasPrefix("AirPlay") }

        init(id: String, name: String, type: String = "AirPlay 2", selected: Bool,
             volume: Int, needsAuth: Bool = false) {
            self.id = id
            self.name = name
            self.type = type
            self.selected = selected
            self.volume = min(max(0, volume), 100)
            self.needsAuth = needsAuth
        }

        private enum CodingKeys: String, CodingKey {
            case id, name, type, selected, volume
            case needsAuth = "needs_auth_key"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(id: try c.decode(String.self, forKey: .id),
                      name: try c.decode(String.self, forKey: .name),
                      type: try c.decode(String.self, forKey: .type),
                      selected: try c.decode(Bool.self, forKey: .selected),
                      volume: try c.decode(Int.self, forKey: .volume),
                      needsAuth: try c.decodeIfPresent(Bool.self, forKey: .needsAuth) ?? false)
        }
    }

    private struct OutputList: Decodable { let outputs: [Output] }
    private struct Change: Encodable {
        var selected: Bool?
        var volume: Int?
    }

    private func request(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw Failure.http(http.statusCode) }
        return data
    }

    /// Keep non-AirPlay entries for route safety. A pipe plays on *all*
    /// selected OwnTone outputs, even ones this app doesn't control.
    func outputs() async throws -> [Output] {
        let data = try await request(URLRequest(url: endpoint))
        guard let list = try? JSONDecoder().decode(OutputList.self, from: data),
              Set(list.outputs.map(\.id)).count == list.outputs.count,
              list.outputs.allSatisfy({ Self.validID($0.id) }) else {
            throw Failure.invalidResponse
        }
        return list.outputs
    }

    // OwnTone returns decimal UInt64 IDs represented as JSON strings.
    private static func validID(_ id: String) -> Bool {
        guard let value = UInt64(id) else { return false }
        return String(value) == id
    }

    private func update(id: String, change: Change) async throws {
        guard Self.validID(id) else { throw Failure.invalidResponse }
        var req = URLRequest(url: endpoint.appendingPathComponent(id))
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(change)
        _ = try await request(req)
    }

    func setSelected(id: String, on: Bool) async throws {
        try await update(id: id, change: Change(selected: on))
    }

    func setVolume(id: String, volume: Int) async throws {
        try await update(id: id, change: Change(volume: min(100, max(0, volume))))
    }
}

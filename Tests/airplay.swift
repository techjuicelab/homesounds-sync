import Foundation

private typealias Output = OwnToneClient.Output

private final class MemoryDefaults: UserDefaults {
    var ids = ["1"]
    override func stringArray(forKey key: String) -> [String]? {
        key == "enabledAirPlayIds" ? ids : nil
    }

    override func set(_ value: Any?, forKey key: String) {
        precondition(key == "enabledAirPlayIds")
        ids = value as! [String]
    }
}

@MainActor private final class Server: OwnToneServing {
    var rows: [Output] = []
    var offline = false
    var denied = false
    var ignoreWrites = false
    var writes: [String] = []
    var suspendSelection = false
    var selectionGate: CheckedContinuation<Void, Never>?

    func outputs() async throws -> [Output] {
        if offline { throw URLError(.cannotConnectToHost) }
        return rows
    }

    func setSelected(id: String, on: Bool) async throws {
        writes.append("\(id) selected \(on)")
        if suspendSelection {
            suspendSelection = false
            await withCheckedContinuation { selectionGate = $0 }
        }
        if denied { throw OwnToneClient.Failure.http(403) }
        if ignoreWrites { return }
        rows = rows.map { o in
            o.id == id ? Output(id: id, name: o.name, selected: on, volume: o.volume) : o
        }
    }

    func setVolume(id: String, volume: Int) async throws {
        writes.append("\(id) volume \(volume)")
        rows = rows.map { o in
            o.id == id ? Output(id: id, name: o.name, selected: o.selected, volume: volume) : o
        }
    }
}

// All requests, including any unexpected endpoints, stay inside this fixture.
private final class Fixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { fatalError() }
        precondition(url.absoluteString == "http://127.0.0.1:3689/api/outputs")
        let json = """
        {"outputs":[{"id":"99","name":"Studio","type":"AirPlay 2","selected":false,
        "volume":60,"requires_auth":true,"needs_auth_key":false},
        {"id":"100","name":"Office","type":"AirPlay","selected":false,
        "volume":55,"needs_auth_key":true}]}
        """
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200,
            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main private enum AirPlayTests {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let client = OwnToneClient(configuration: config)
        let decoded = try await client.outputs()
        precondition(decoded.count == 2 && !decoded[0].needsAuth && decoded[1].needsAuth)
        do {
            try await client.setSelected(id: "../", on: true)
            fatalError("invalid output id accepted")
        } catch OwnToneClient.Failure.invalidResponse {}

        let defaults = MemoryDefaults()
        let server = Server()
        let home = Output(id: "1", name: "Home", selected: false, volume: 30)
        let existing = Output(id: "2", name: "Kitchen", selected: true, volume: 15)
        let model = AirPlayManager(defaults: defaults, client: server)
        model.languageCode = "en"
        precondition(model.desired == ["1"])
        model.setSelected("2", on: true)
        model.setVolume("1", volume: 42)
        server.rows = [existing]
        model.refresh()
        await model.waitUntilIdle()
        precondition(server.writes.isEmpty && model.activeIDs.isEmpty && model.online)
        precondition(defaults.ids == ["1", "2"])

        model.setRunning(true)
        precondition(model.activeIDs.isEmpty, "Do not stream on a pre-start snapshot")
        await model.waitUntilIdle()
        precondition(model.activeIDs == ["2"] && model.errorMessage != nil)
        server.rows.append(home)
        model.refresh()
        await model.waitUntilIdle()
        precondition(model.activeIDs == ["1", "2"] && model.errorMessage == nil)
        precondition(server.writes == ["1 selected true", "1 volume 42"])
        for i in 0...115 { model.setVolume("1", volume: i) }
        await model.waitUntilIdle()
        precondition(server.writes.count == 3 && model.volume(for: "1") == 100)

        server.rows.append(Output(id: "3", name: "DAC", type: "ALSA", selected: true, volume: 11))
        model.refresh()
        await model.waitUntilIdle()
        precondition(model.outputs.count == 2 && model.activeIDs.isEmpty && model.unexpectedNames == ["DAC"])
        server.rows.removeLast()
        server.offline = true
        model.refresh()
        await model.waitUntilIdle()
        precondition(!model.online && model.activeIDs.isEmpty && model.errorMessage != nil)
        server.offline = false
        server.rows = [existing, home]
        model.refresh()
        await model.waitUntilIdle()
        precondition(model.activeIDs.count == 2 && server.writes.last == "1 selected true")

        model.setRunning(false)
        await model.waitUntilIdle()
        precondition(server.writes.last == "1 selected false" && server.rows[0].selected)
        precondition(server.writes.allSatisfy { $0.hasPrefix("1 ") })
        model.setSelected("2", on: false)
        server.rows = [Output(id: "1", name: "Home", selected: false, volume: 8, needsAuth: true)]
        server.writes.removeAll()
        model.setRunning(true)
        await model.waitUntilIdle()
        precondition(model.errorMessage?.contains("pairing") == true && server.writes.isEmpty)
        server.rows = [home]
        server.denied = true
        model.refresh()
        await model.waitUntilIdle()
        precondition(model.online && model.errorMessage?.contains("403") == true && model.activeIDs.isEmpty)
        server.denied = false
        server.ignoreWrites = true
        model.refresh()
        await model.waitUntilIdle()
        precondition(model.errorMessage?.contains("confirm") == true && model.activeIDs.isEmpty)

        server.ignoreWrites = false
        server.suspendSelection = true
        model.refresh()
        let deadline = ContinuousClock.now + .seconds(2)
        while server.selectionGate == nil && ContinuousClock.now < deadline { await Task.yield() }
        precondition(server.selectionGate != nil, "Selection did not start")
        model.setRunning(false)
        server.selectionGate?.resume()
        await model.waitUntilIdle()
        precondition(!server.rows[0].selected && !model.isRunning && model.activeIDs.isEmpty)
        precondition(server.writes.suffix(2) == ["1 selected true", "1 selected false"])

        model.setRunning(true)
        await model.waitUntilIdle()
        precondition(model.activeIDs == ["1"])
        server.offline = true
        model.setRunning(false)
        await model.waitUntilIdle()
        server.offline = false
        server.writes.removeAll()
        model.refresh()
        await model.waitUntilIdle()
        precondition(server.writes.isEmpty, "Poll after a failed stop mutated a route while off")

        print("AirPlay API, offline editing, confirmed routes, reconnect, auth, volume, ownership and stop race passed.")
    }
}

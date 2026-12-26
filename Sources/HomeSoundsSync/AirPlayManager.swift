import Foundation
import Observation

/// One serialized worker owns every HTTP operation. UI edits coalesce while
/// a request is in flight and a read-back confirms changes before playback.
@MainActor @Observable
final class AirPlayManager {
    typealias Output = OwnToneClient.Output
    private static let selectionKey = "enabledAirPlayIds"
    private let defaults: UserDefaults
    private let client: OwnToneServing
    private(set) var outputs: [Output] = []
    private(set) var desired: Set<String>
    private(set) var isRunning = false
    private(set) var online = false
    private(set) var refreshing = false
    var languageCode = Locale.preferredLanguages.first?.hasPrefix("ko") == true ? "ko" : "en"

    private var otherSelected: [String] = []
    private var pendingVolume: [String: Int] = [:]
    private var problem: Problem?
    private var verified = false
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var owned: Set<String> = []
    @ObservationIgnored private var queued = false
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var releaseOnStop = false
    @ObservationIgnored private var volumeTask: Task<Void, Never>?

    private enum Problem {
        case unreachable, invalid, status(Int), unconfirmed(String), volume(String)
    }

    init(defaults: UserDefaults = .standard, client: OwnToneServing = OwnToneClient()) {
        self.defaults = defaults
        self.client = client
        desired = Set(defaults.stringArray(forKey: Self.selectionKey) ?? [])
    }

    /// A speaker selected by another client must never be silently disabled.
    /// Hold back the pipe instead of forwarding audio there by accident.
    var unexpectedNames: [String] {
        otherSelected + outputs.filter { $0.selected && !desired.contains($0.id) }.map(\.name)
    }

    var activeIDs: Set<String> {
        guard isRunning, online, verified, unexpectedNames.isEmpty else { return [] }
        return Set(outputs.filter { $0.selected && !$0.needsAuth && desired.contains($0.id) }.map(\.id))
    }

    var errorMessage: String? {
        let ko = languageCode == "ko"
        if let problem {
            switch problem {
            case .unreachable:
                return ko ? "OwnTone에 연결할 수 없습니다. 서버 실행 상태를 확인하세요."
                          : "Cannot reach OwnTone. Check that the local server is running."
            case .invalid:
                return ko ? "OwnTone 응답을 읽을 수 없습니다. 서버 버전을 확인하세요."
                          : "Cannot read the OwnTone response. Check the server version."
            case .status(let code):
                return ko ? "OwnTone 요청에 실패했습니다 (HTTP \(code))."
                          : "OwnTone request failed (HTTP \(code))."
            case .unconfirmed(let name):
                return ko ? "\(name) 연결 상태를 확인할 수 없습니다. OwnTone에서 기기를 확인하세요."
                          : "Could not confirm the selection for \(name). Check OwnTone."
            case .volume(let name):
                return ko ? "\(name) 음량 변경을 확인하지 못했습니다."
                          : "Could not confirm the volume for \(name)."
            }
        }
        if !desired.isEmpty, !unexpectedNames.isEmpty {
            let names = unexpectedNames.joined(separator: ", ")
            return ko ? "OwnTone에서 다른 출력(\(names))을 해제해야 전송할 수 있습니다."
                      : "Deselect the other outputs (\(names)) in OwnTone to start streaming."
        }
        if let speaker = outputs.first(where: { desired.contains($0.id) && $0.needsAuth }) {
            return ko ? "OwnTone에서 \(speaker.name) 페어링을 완료하세요."
                      : "Finish pairing \(speaker.name) in OwnTone."
        }
        if isRunning && online && !desired.isSubset(of: Set(outputs.map(\.id))) {
            return ko ? "선택한 AirPlay 스피커를 찾는 중입니다." : "Waiting for a selected AirPlay speaker."
        }
        return nil
    }

    func setRunning(_ on: Bool) {
        guard on != isRunning else { return }
        revision += 1
        verified = false
        isRunning = on
        releaseOnStop = !on
        if !on { volumeTask?.cancel() }
        refresh()
    }

    func setSelected(_ id: String, on: Bool) {
        guard desired.contains(id) != on else { return }
        if isRunning {
            revision += 1
            verified = false
        }
        if on { desired.insert(id) }
        else {
            desired.remove(id)
            pendingVolume[id] = nil
        }
        defaults.set(desired.sorted(), forKey: Self.selectionKey)
        if isRunning { refresh() }
    }

    func volume(for id: String) -> Int {
        pendingVolume[id] ?? outputs.first(where: { $0.id == id })?.volume ?? 50
    }

    func setVolume(_ id: String, volume: Int) {
        pendingVolume[id] = max(0, min(100, volume))
        guard isRunning, desired.contains(id) else { return }
        volumeTask?.cancel()
        volumeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            self?.refresh()
        }
    }

    #if DEBUG
    @ObservationIgnored private var preview = false
    func setPreviewOutputs(_ values: [Output]) {
        preview = true
        worker?.cancel()
        accept(values)
        problem = nil
    }
    #endif

    func refresh() {
        #if DEBUG
        if preview { verified = isRunning; return }
        #endif
        queued = true
        guard worker == nil else { return }
        refreshing = true
        worker = Task { [weak self] in
            guard let self else { return }
            while self.queued && !Task.isCancelled {
                self.queued = false
                await self.reconcile()
            }
            self.refreshing = false
            self.worker = nil
        }
    }

    func waitUntilIdle() async {
        await volumeTask?.value
        while let worker { await worker.value }
    }

    private func accept(_ values: [Output]) {
        online = true
        otherSelected = values.filter { !$0.isAirPlay && $0.selected }.map(\.name)
        outputs = values.filter(\.isAirPlay)
    }

    private static func describe(_ error: Error) -> Problem {
        switch error {
        case OwnToneClient.Failure.http(let code): return .status(code)
        case OwnToneClient.Failure.invalidResponse: return .invalid
        default: return .unreachable
        }
    }

    private func reconcile() async {
        // Results from a poll started before Start/Stop or a selection edit
        // must not allow a stale route to send samples to the FIFO.
        let ticket = revision
        do {
            let values = try await client.outputs()
            guard !Task.isCancelled, ticket == revision else { return }
            accept(values)
            guard isRunning || releaseOnStop else { problem = nil; return }

            var failure: Problem?
            var changes: [String: Bool] = [:]
            var volumes: [String: Int] = [:]
            let stopping = releaseOnStop
            releaseOnStop = false

            // Release only selections changed by us. An already selected
            // speaker, even if desired, belongs to its original controller.
            for output in outputs where owned.contains(output.id) {
                guard !Task.isCancelled, ticket == revision else { return }
                if !output.selected { owned.remove(output.id); continue }
                guard !isRunning || !desired.contains(output.id) else { continue }
                do {
                    try await client.setSelected(id: output.id, on: false)
                    changes[output.id] = false
                } catch { failure = Self.describe(error) }
            }

            for output in outputs {
                guard !Task.isCancelled, ticket == revision else { return }
                guard isRunning, desired.contains(output.id), !output.needsAuth else { continue }
                do {
                    if !output.selected {
                        try await client.setSelected(id: output.id, on: true)
                        owned.insert(output.id)
                        changes[output.id] = true
                    }
                    if ticket == revision, let target = pendingVolume[output.id] {
                        try await client.setVolume(id: output.id, volume: target)
                        volumes[output.id] = target
                    }
                } catch { failure = Self.describe(error) }
            }

            guard !Task.isCancelled, ticket == revision else { return }
            if !changes.isEmpty || !volumes.isEmpty || failure != nil {
                let confirmed = try await client.outputs()
                guard !Task.isCancelled, ticket == revision else { return }
                accept(confirmed)
                for output in outputs {
                    if let selected = changes[output.id] {
                        if selected != output.selected { failure = .unconfirmed(output.name) }
                        if !output.selected { owned.remove(output.id) }
                    }
                    if let target = volumes[output.id], pendingVolume[output.id] == target {
                        pendingVolume[output.id] = nil
                        if target != output.volume { failure = .volume(output.name) }
                    }
                }
            }
            if stopping && !isRunning { owned.removeAll() }
            problem = failure
            verified = isRunning
        } catch {
            guard !Task.isCancelled, ticket == revision else { return }
            if !isRunning {
                // A failed stop must not cause unsolicited writes on an
                // unrelated future refresh after the service returns.
                owned.removeAll()
                releaseOnStop = false
            }
            verified = false
            online = false
            outputs = []
            otherSelected = []
            problem = Self.describe(error)
        }
    }
}

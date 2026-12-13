import Foundation

public enum StateStoreError: Error, LocalizedError, Equatable, Sendable {
    case corruptedStateFile(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .corruptedStateFile(let path):
            return "Saved state is invalid; refusing to overwrite \(path)"
        case .writeFailed(let detail):
            return "Could not save Radio Atlas state: \(detail)"
        }
    }
}

public actor StateStore {
    public let fileURL: URL
    private var cachedState: PersistedState?
    private var fileCorrupted = false

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            let dir = appSupport.appendingPathComponent("RadioAtlas", isDirectory: true)
            self.fileURL = dir.appendingPathComponent("state.json")
        }
        try? FileManager.default.createDirectory(
            at: self.fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    public func load() throws -> PersistedState {
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            let initial = PersistedState()
            try persist(initial)
            cachedState = initial
            fileCorrupted = false
            return initial
        }

        let attrs = try fm.attributesOfItem(atPath: fileURL.path)
        let size = (attrs[.size] as? Int) ?? 0
        guard size > 0, size <= PersistedState.maxFileBytes else {
            fileCorrupted = true
            throw StateStoreError.corruptedStateFile(fileURL.path)
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let state = try JSONDecoder().decode(PersistedState.self, from: data)
            cachedState = state
            fileCorrupted = false
            return state
        } catch {
            fileCorrupted = true
            throw StateStoreError.corruptedStateFile(fileURL.path)
        }
    }

    public func toggleFavorite(_ station: Station) throws -> PersistedState {
        var state = try ensureEditableState()
        if state.favorites.contains(where: { $0.uuid == station.uuid }) {
            state.favorites.removeAll { $0.uuid == station.uuid }
        } else {
            var updated = [station]
            updated.append(contentsOf: state.favorites.filter { $0.uuid != station.uuid })
            state.favorites = Array(updated.prefix(PersistedState.maxFavorites))
        }
        try persist(state)
        cachedState = state
        return state
    }

    public func recordPlayed(_ station: Station) throws -> PersistedState {
        var state = try ensureEditableState()
        var updated = [station]
        updated.append(contentsOf: state.recent.filter { $0.uuid != station.uuid })
        state.recent = Array(updated.prefix(PersistedState.maxRecent))
        state.lastStationUUID = station.uuid
        try persist(state)
        cachedState = state
        return state
    }

    public func setVolume(_ volume: Int) throws -> PersistedState {
        var state = try ensureEditableState()
        state.volume = min(100, max(0, volume))
        try persist(state)
        cachedState = state
        return state
    }

    public func setMuted(_ isMuted: Bool) throws -> PersistedState {
        var state = try ensureEditableState()
        state.isMuted = isMuted
        try persist(state)
        cachedState = state
        return state
    }

    public func setOutput(_ outputUID: String) throws -> PersistedState {
        var state = try ensureEditableState()
        state.output = outputUID
        try persist(state)
        cachedState = state
        return state
    }

    public func updatePreferences(_ mutate: @Sendable (inout PersistedState) -> Void) throws -> PersistedState {
        var state = try ensureEditableState()
        mutate(&state)
        state.volume = min(100, max(0, state.volume))
        state.favorites = Array(state.favorites.prefix(PersistedState.maxFavorites))
        state.recent = Array(state.recent.prefix(PersistedState.maxRecent))
        try persist(state)
        cachedState = state
        return state
    }

    private func ensureEditableState() throws -> PersistedState {
        if fileCorrupted {
            throw StateStoreError.corruptedStateFile(fileURL.path)
        }
        if let cachedState {
            return cachedState
        }
        return try load()
    }

    private func persist(_ state: PersistedState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        guard data.count <= PersistedState.maxFileBytes else {
            throw StateStoreError.writeFailed("State exceeds maximum size")
        }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }
}

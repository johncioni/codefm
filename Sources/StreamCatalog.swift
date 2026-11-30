import Foundation
import os

struct StreamCatalog: Equatable {
    let schemaVersion: Int
    let defaultStreamId: String
    let streams: [Stream]

    func stream(withId id: String) -> Stream? {
        streams.first(where: { $0.id == id })
    }
}

extension StreamCatalog {
    enum ValidationError: Error, Equatable {
        case unsupportedSchemaVersion(Int)
        case noUsableStreams
    }

    enum RefreshResult: Equatable {
        case noAnswer
        case answered(StreamCatalog?)

        var catalog: StreamCatalog? {
            if case let .answered(catalog) = self { return catalog }
            return nil
        }
    }

    typealias Fetch = (URLRequest, @escaping (Data?, URLResponse?) -> Void) -> Void

    private static let logger = Logger(subsystem: "com.johncioni.codefm", category: "StreamCatalog")
    static let bundledResourceName = "streams"
    static let bundledResourceExtension = "json"

    private static let remoteURL = URL(string:
        "https://raw.githubusercontent.com/johncioni/codefm/main/Resources/streams.json"
    )!

    static func loadBundled() throws -> StreamCatalog {
        // In the .app, streams.json is shipped flat in Contents/Resources/ — see
        // build-app.sh. In SwiftPM (tests / `swift run`), it lives in the package
        // resource bundle. Try Bundle.main first so the .app codesign layout
        // doesn't need a nested loose bundle.
        let url = Bundle.main.url(
            forResource: bundledResourceName,
            withExtension: bundledResourceExtension
        ) ?? Bundle.module.url(
            forResource: bundledResourceName,
            withExtension: bundledResourceExtension
        )
        guard let url else {
            throw NSError(
                domain: "CodeFM.StreamCatalog", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Bundled streams.json missing"]
            )
        }
        let data = try Data(contentsOf: url)
        return try decode(from: data)
    }

    /// Accept schema 1 catalogs with at least one usable stream. Required top-level
    /// fields must decode; malformed individual entries are logged and dropped.
    static func decode(from data: Data) throws -> StreamCatalog {
        let raw = try JSONDecoder().decode(RawCatalog.self, from: data)
        guard raw.schemaVersion == 1 else {
            throw ValidationError.unsupportedSchemaVersion(raw.schemaVersion)
        }
        let parsedStreams: [Stream] = raw.streams.compactMap { rawValue in
            do {
                return try JSONDecoder().decode(Stream.self, from: rawValue)
            } catch {
                logger.warning("Skipping malformed stream entry: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        guard !parsedStreams.isEmpty else {
            throw ValidationError.noUsableStreams
        }
        return StreamCatalog(
            schemaVersion: raw.schemaVersion,
            defaultStreamId: raw.defaultStreamId,
            streams: parsedStreams
        )
    }

    /// Sandboxed cache directory:
    /// ~/Library/Containers/com.johncioni.codefm/Data/Library/Application Support/Code FM/
    static var cacheURL: URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!
        let dir = appSupport.appendingPathComponent("Code FM", isDirectory: true)
        return dir.appendingPathComponent("streams.json")
    }

    /// Load with the bundled→cache→remote precedence described in the spec.
    /// - Synchronous: returns the best available catalog right now (cache if present, else bundled).
    /// - Refreshes remotely and caches accepted responses; completion receives the update or current catalog
    ///   and whether the fetch got an HTTP answer.
    static func loadAtLaunch(completion: ((StreamCatalog, RefreshResult) -> Void)? = nil) -> StreamCatalog {
        loadAtLaunch(cacheURL: cacheURL, fetch: fetchRemote, completion: completion)
    }

    static func loadAtLaunch(
        cacheURL: URL,
        fetch: Fetch,
        completion: ((StreamCatalog, RefreshResult) -> Void)? = nil
    ) -> StreamCatalog {
        let current: StreamCatalog
        let cached = try? loadFromCache(at: cacheURL)
        let bundled = try? loadBundled()

        // Prefer the cache only when it's at least as fresh as the bundled file.
        // Without this check, an app-update that brings a fresher streams.json
        // is masked by yesterday's cache until the background remote refresh
        // wins the race.
        if let cached, isCacheFresherThanBundle(cacheURL: cacheURL) {
            current = cached
        } else if let bundled {
            current = bundled
        } else if let cached {
            current = cached
        } else {
            preconditionFailure("Code FM's bundled stream catalog is missing or invalid")
        }

        refreshRemoteInBackground(cacheURL: cacheURL, fetch: fetch) { updated in
            completion?(updated.catalog ?? current, updated)
        }

        return current
    }

    private static func isCacheFresherThanBundle(cacheURL: URL) -> Bool {
        guard
            let bundleURL = Bundle.main.url(
                forResource: bundledResourceName,
                withExtension: bundledResourceExtension
            ) ?? Bundle.module.url(
                forResource: bundledResourceName,
                withExtension: bundledResourceExtension
            ),
            let cacheAttrs = try? FileManager.default.attributesOfItem(atPath: cacheURL.path),
            let bundleAttrs = try? FileManager.default.attributesOfItem(atPath: bundleURL.path),
            let cacheDate = cacheAttrs[.modificationDate] as? Date,
            let bundleDate = bundleAttrs[.modificationDate] as? Date
        else {
            // Conservative: if we can't compare, fall through to bundled.
            return false
        }
        return cacheDate >= bundleDate
    }

    private static func loadFromCache(at cacheURL: URL) throws -> StreamCatalog {
        let data = try Data(contentsOf: cacheURL)
        return try decode(from: data)
    }

    static func refreshRemoteInBackground(
        cacheURL: URL = cacheURL,
        fetch: Fetch = fetchRemote,
        _ done: @escaping (RefreshResult) -> Void
    ) {
        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 5
        // GitHub raw sets cache-control: max-age=300 — without bypassing the
        // local URLCache, the second launch of a session can replay a stale
        // body and silently drop catalog changes that just shipped.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        fetch(request) { data, response in
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { done(.noAnswer) }
                return
            }
            guard
                let data, http.statusCode == 200,
                let catalog = try? decode(from: data)
            else {
                DispatchQueue.main.async { done(.answered(nil)) }
                return
            }
            try? FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? data.write(to: cacheURL, options: .atomic)
            DispatchQueue.main.async { done(.answered(catalog)) }
        }
    }

    private static func fetchRemote(request: URLRequest, done: @escaping (Data?, URLResponse?) -> Void) {
        URLSession.shared.dataTask(with: request) { data, response, _ in
            done(data, response)
        }.resume()
    }

    private struct RawCatalog: Decodable {
        let schemaVersion: Int
        let defaultStreamId: String
        let streams: [Data]

        private enum CodingKeys: String, CodingKey {
            case schemaVersion, defaultStreamId, streams
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
            self.defaultStreamId = try c.decode(String.self, forKey: .defaultStreamId)

            // Re-serialize each stream object as Data so individual decode failures
            // throw locally inside decode(from:) and can be skipped without losing
            // the rest of the catalog.
            var arrayContainer = try c.nestedUnkeyedContainer(forKey: .streams)
            var rawStreams: [Data] = []
            while !arrayContainer.isAtEnd {
                let dict = try arrayContainer.decode(AnyDecodableDict.self)
                let data = try JSONSerialization.data(withJSONObject: dict.value, options: [])
                rawStreams.append(data)
            }
            self.streams = rawStreams
        }
    }

    /// Helper that captures a JSON object as a `[String: Any]` so it can be re-serialized
    /// and decoded independently per entry (enables per-entry tolerance).
    private struct AnyDecodableDict: Decodable {
        let value: [String: Any]
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let dict = try? container.decode([String: AnyCodable].self) {
                self.value = dict.mapValues(\.value)
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Expected JSON object for stream entry"
                )
            }
        }
    }

    private struct AnyCodable: Decodable {
        let value: Any
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self.value = NSNull()
            } else if let b = try? container.decode(Bool.self) {
                self.value = b
            } else if let i = try? container.decode(Int.self) {
                self.value = i
            } else if let d = try? container.decode(Double.self) {
                self.value = d
            } else if let s = try? container.decode(String.self) {
                self.value = s
            } else if let a = try? container.decode([AnyCodable].self) {
                self.value = a.map(\.value)
            } else if let o = try? container.decode([String: AnyCodable].self) {
                self.value = o.mapValues(\.value)
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unsupported JSON value"
                )
            }
        }
    }
}

enum CatalogRefreshTrigger: Equatable {
    case launch, stationOffline, networkRecovery, wake, periodic

    var allowsOfflineAutoplay: Bool { self == .launch || self == .stationOffline }
}

/// App-lifetime refresh triggers. Created on main immediately before the launch fetch;
/// only HTTP responses start the fifteen-minute limit, including at launch.
final class CatalogRefreshScheduler {
    typealias Refresh = (@escaping (StreamCatalog.RefreshResult) -> Void) -> Void

    private let notificationCenter: NotificationCenter
    private let now: () -> Date
    private let refresh: Refresh
    private let onUpdate: (StreamCatalog, CatalogRefreshTrigger) -> Void
    private var lastAnswer: Date?
    private var isRefreshing = true // The launch fetch is already owned by loadAtLaunch.
    private var observers: [NSObjectProtocol] = []
    private(set) var timer: Timer?

    init(notificationCenter: NotificationCenter = .default, now: @escaping () -> Date = Date.init,
         refresh: @escaping Refresh = { StreamCatalog.refreshRemoteInBackground($0) },
         onUpdate: @escaping (StreamCatalog, CatalogRefreshTrigger) -> Void) {
        self.notificationCenter = notificationCenter
        self.now = now
        self.refresh = refresh
        self.onUpdate = onUpdate
        observers = [(Notification.Name.codeFMNetworkCameBack, CatalogRefreshTrigger.networkRecovery),
                     (.codeFMDidWake, .wake)].map { name, trigger in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshIfNeeded(trigger: trigger)
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            self?.refreshIfNeeded(trigger: .periodic)
        }
    }

    deinit {
        timer?.invalidate()
        observers.forEach { notificationCenter.removeObserver($0) }
    }

    func launchRefreshCompleted(_ result: StreamCatalog.RefreshResult) {
        recordResponse(result)
    }

    private func recordResponse(_ result: StreamCatalog.RefreshResult) {
        isRefreshing = false
        if case .answered = result { lastAnswer = now() }
    }

    func stationWentOffline() {
        refreshIfNeeded(trigger: .stationOffline)
    }

    private func refreshIfNeeded(trigger: CatalogRefreshTrigger) {
        let date = now()
        guard !isRefreshing, lastAnswer.map({ date.timeIntervalSince($0) >= 15 * 60 }) ?? true else { return }
        isRefreshing = true
        refresh { [weak self] result in
            guard let self else { return }
            self.recordResponse(result)
            if let catalog = result.catalog { self.onUpdate(catalog, trigger) }
        }
    }
}

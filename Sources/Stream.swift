import Foundation

enum Subgenre: String, Codable {
    case lofi
    case jazzhop
    case synthwave
    case ambient
    case brand
    case other

    /// Tolerant decoding — unknown values map to `.other` rather than throwing.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Subgenre(rawValue: raw) ?? .other
    }

    var displayName: String {
        switch self {
        case .lofi: return "Lo-fi"
        case .jazzhop: return "Jazzhop"
        case .synthwave: return "Synthwave"
        case .ambient: return "Ambient"
        case .brand: return "Brand"
        case .other: return "Other"
        }
    }
}

enum StreamType: Equatable {
    case youtubeLive(videoId: String, channelLiveUrl: URL, liveFallback: Bool)
    case directAudio(url: URL)
}

struct Attribution: Codable, Equatable {
    let artist: String
    let website: URL
}

struct Stream: Identifiable, Equatable {
    let id: String
    let displayName: String
    let subgenre: Subgenre
    let type: StreamType
    let attribution: Attribution
    let description: String
    let providerLabel: String

    static func == (lhs: Stream, rhs: Stream) -> Bool { lhs.id == rhs.id }
}

extension Stream: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, displayName, subgenre, type
        case videoId, channelLiveUrl, liveFallback, url
        case attribution, description, providerLabel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.subgenre = try c.decode(Subgenre.self, forKey: .subgenre)
        self.attribution = try c.decode(Attribution.self, forKey: .attribution)
        try Self.requireHTTPS(attribution.website, forKey: .attribution, in: c)
        self.description = try c.decode(String.self, forKey: .description)
        self.providerLabel = try c.decode(String.self, forKey: .providerLabel)

        let typeStr = try c.decode(String.self, forKey: .type)
        switch typeStr {
        case "youtube_live":
            let videoId = try c.decode(String.self, forKey: .videoId)
            guard videoId.utf8.count == 11,
                  videoId.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else {
                throw DecodingError.dataCorruptedError(
                    forKey: .videoId, in: c, debugDescription: "Invalid YouTube video ID"
                )
            }
            let channelLiveUrl = try c.decode(URL.self, forKey: .channelLiveUrl)
            try Self.requireHTTPS(channelLiveUrl, forKey: .channelLiveUrl, in: c)
            let liveFallback = try c.decodeIfPresent(Bool.self, forKey: .liveFallback) ?? true
            self.type = .youtubeLive(videoId: videoId, channelLiveUrl: channelLiveUrl, liveFallback: liveFallback)
        case "direct_audio":
            let url = try c.decode(URL.self, forKey: .url)
            try Self.requireHTTPS(url, forKey: .url, in: c)
            self.type = .directAudio(url: url)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: c,
                debugDescription: "Unknown stream type '\(typeStr)'"
            )
        }
    }

    private static func requireHTTPS(
        _ url: URL, forKey key: CodingKeys, in container: KeyedDecodingContainer<CodingKeys>
    ) throws {
        guard url.scheme?.lowercased() == "https" else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: container, debugDescription: "Catalog URLs must use HTTPS"
            )
        }
    }
}

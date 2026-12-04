import Foundation

// MARK: - Feed items

struct VideoItem: Codable, Equatable {
    var id: String
    var title: String = ""
    var channelName: String = ""
    var channelId: String = ""
    var channelAvatar: String = ""
    var thumbnail: String = ""
    var duration: String = ""
    var views: String = ""
    var published: String = ""
    var isLive: Bool = false
    var isUpcoming: Bool = false
    var isShort: Bool = false
    /// Resume progress (0-100) reported by the account history; nil when unknown.
    var watchedPercent: Int?

    init(id: String) { self.id = id }

    enum CodingKeys: String, CodingKey {
        case id, title, channelName, channelId, channelAvatar, thumbnail, duration, views, published
        case isLive, isUpcoming, isShort
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        channelName = try c.decodeIfPresent(String.self, forKey: .channelName) ?? ""
        channelId = try c.decodeIfPresent(String.self, forKey: .channelId) ?? ""
        channelAvatar = try c.decodeIfPresent(String.self, forKey: .channelAvatar) ?? ""
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail) ?? ""
        duration = try c.decodeIfPresent(String.self, forKey: .duration) ?? ""
        views = try c.decodeIfPresent(String.self, forKey: .views) ?? ""
        published = try c.decodeIfPresent(String.self, forKey: .published) ?? ""
        isLive = try c.decodeIfPresent(Bool.self, forKey: .isLive) ?? false
        isUpcoming = try c.decodeIfPresent(Bool.self, forKey: .isUpcoming) ?? false
        isShort = try c.decodeIfPresent(Bool.self, forKey: .isShort) ?? false
    }

    /// Always usable thumbnail URL (falls back to the public i.ytimg.com pattern).
    var thumbnailURL: URL? {
        if !thumbnail.isEmpty { return URL(string: thumbnail) }
        return URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
    }

    var durationSeconds: Int? { return Format.parseDuration(duration) }
}

struct ChannelItem: Codable, Equatable {
    var id: String
    var name: String = ""
    var handle: String = ""
    var avatar: String = ""
    var subscribers: String = ""
    var videoCount: String = ""

    init(id: String) { self.id = id }

    enum CodingKeys: String, CodingKey { case id, name, handle, avatar, subscribers, videoCount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        subscribers = try c.decodeIfPresent(String.self, forKey: .subscribers) ?? ""
        videoCount = try c.decodeIfPresent(String.self, forKey: .videoCount) ?? ""
    }
}

struct PlaylistItem: Codable, Equatable {
    var id: String
    var title: String = ""
    var channelName: String = ""
    var thumbnail: String = ""
    var videoCount: String = ""

    init(id: String) { self.id = id }

    enum CodingKeys: String, CodingKey { case id, title, channelName, thumbnail, videoCount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        channelName = try c.decodeIfPresent(String.self, forKey: .channelName) ?? ""
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail) ?? ""
        videoCount = try c.decodeIfPresent(String.self, forKey: .videoCount) ?? ""
    }
}

enum FeedItem {
    case video(VideoItem)
    case channel(ChannelItem)
    case playlist(PlaylistItem)
    case shorts([VideoItem])
    /// Plain text page content (channel "About").
    case text(String)
}

struct FeedSection {
    var title: String
    var items: [FeedItem]
}

struct FeedPage {
    var items: [FeedItem] = []
    var sections: [FeedSection] = []
    var continuation: String?

    var videos: [VideoItem] {
        var out: [VideoItem] = []
        for it in items {
            switch it {
            case .video(let v): out.append(v)
            case .shorts(let list): out.append(contentsOf: list)
            default: break
            }
        }
        return out
    }
}

// MARK: - Pages

struct ChannelTab {
    /// The Videos tab (visionOS params).
    static let videosParams = "EgZ2aWRlb3PyBgQKAjoA"
    /// The Live tab, the "streams" grid. Only the WEB client has it: the visionOS client answers these params with Home.
    static let liveParams = "EgdzdHJlYW1z8gYECgJ6AA=="

    var title: String
    var params: String
    var selected: Bool

    /// Whether `params` are those of the Live tab. Responses name them percent-encoded (`%3D%3D`), so both forms count.
    static func isLive(params: String) -> Bool {
        return (params.removingPercentEncoding ?? params) == liveParams
    }

    var isLive: Bool { return ChannelTab.isLive(params: params) }
}

/// The Live tab of a channel: whether the channel has one and, when it does, its first page (WEB client).
struct ChannelLiveTab {
    var present = false
    var page = FeedPage()
}

struct ChannelInfo {
    var id: String
    var name: String = ""
    var handle: String = ""
    var avatar: String = ""
    var banner: String = ""
    var subscribers: String = ""
    var videoCount: String = ""
    var verified: Bool = false
    var tabs: [ChannelTab] = []
    var firstPage: FeedPage = FeedPage()

    init(id: String) { self.id = id }

    var asItem: ChannelItem {
        var c = ChannelItem(id: id)
        c.name = name
        c.handle = handle
        c.avatar = avatar
        c.subscribers = subscribers
        c.videoCount = videoCount
        return c
    }

    /// Puts the Live tab after the Videos tab, as the official app orders its tabs (after the first tab when there is no
    /// Videos tab). Returns the index of the new tab, or nil when the channel already lists one.
    @discardableResult
    mutating func insertLiveTab(title: String) -> Int? {
        if tabs.contains(where: { $0.isLive }) { return nil }
        let videos = tabs.firstIndex { ($0.params.removingPercentEncoding ?? $0.params) == ChannelTab.videosParams }
        let at = min((videos ?? 0) + 1, tabs.count)
        tabs.insert(ChannelTab(title: title, params: ChannelTab.liveParams, selected: false), at: at)
        return at
    }
}

struct PlaylistInfo {
    var id: String
    var title: String = ""
    var owner: String = ""
    var ownerId: String = ""
    var stats: [String] = []
    var thumbnail: String = ""
    var firstPage: FeedPage = FeedPage()

    init(id: String) { self.id = id }
}

struct Comment {
    var id: String
    var author: String = ""
    var authorId: String = ""
    var avatar: String = ""
    var text: String = ""
    var likes: String = ""
    var published: String = ""
    var replyCount: Int = 0
    /// The `params` of the replies panel this comment opens (see `InnerTube.replies`); nil when it has no replies button.
    var repliesToken: String?
    var isOwner: Bool = false
    var isPinned: Bool = false
    /// True for the replies of a comment (they are never listed with the comments).
    var isReply: Bool = false

    init(id: String) { self.id = id }
}

struct CommentPage {
    var comments: [Comment] = []
    var continuation: String?
    var totalText: String = ""
    var sortTokens: [(title: String, token: String)] = []
}

struct WatchInfo {
    var videoId: String
    var title: String = ""
    var views: String = ""
    var viewsShort: String = ""
    var date: String = ""
    /// On air now, guessed from the view-count text of the watch page ("N人が視聴中" / "N watching"). That text depends on
    /// the language, so this is only the fallback: `isOnAir(player:)` prefers the player's flag.
    var isLive: Bool = false
    var description: String = ""
    var likeText: String = ""
    var likeCount: Int?
    var channel: ChannelItem?
    var related: FeedPage = FeedPage()
    var commentsToken: String?
    var commentCount: String = ""
    var commentSortTokens: [(title: String, token: String)] = []
    var autoplay: VideoItem?
    var queue: [VideoItem] = []
    var queueTitle: String = ""
    var queueIndex: Int = 0

    init(videoId: String) { self.videoId = videoId }

    /// Whether the stream is on air. The player's flag (`PlaybackInfo.isLiveNow`, YouTube's `videoDetails.isLive`) decides
    /// once the playback of this video has come back; it does not depend on the language. Until then `isLive` stands in.
    /// Its chat is read with `InnerTube.liveChatInfo`.
    func isOnAir(player: PlaybackInfo?) -> Bool {
        if let p = player, p.videoId == videoId { return p.isLiveNow }
        return isLive
    }
}

// MARK: - Playback

struct CaptionTrack {
    var languageCode: String
    var name: String
    var url: String
    var isAuto: Bool
}

/// One audio track of a video that has several (the original, dubbed languages, audio description).
struct AudioTrackInfo {
    /// "ja.3": the language tag, a dot and a version number.
    var id: String
    /// In the language of the request ("日本語", "英語（オリジナル）").
    var name: String
    /// The original audio of the video.
    var isDefault: Bool

    /// "ja" / "zh-Hans": the id without its version.
    var languageTag: String {
        return String(id.split(separator: ".", maxSplits: 1).first ?? "")
    }
}

struct AdaptiveFormat {
    var height: Int
    var url: URL
    var bitrate: Int
    var contentLength: Int64
}

struct PlaybackInfo {
    var videoId: String
    var title: String = ""
    var author: String = ""
    var channelId: String = ""
    var thumbnail: String = ""
    var duration: Double = 0
    var isLive: Bool = false
    /// On air now: the player's `videoDetails.isLive`. The watch page follows it (see `WatchInfo.isOnAir`).
    var isLiveNow: Bool = false
    var hlsURL: URL?
    var videoURL: URL?
    var audioURL: URL?
    var progressiveURL: URL?
    var captions: [CaptionTrack] = []
    var videoFormats: [AdaptiveFormat] = []
    /// Formats of the original audio track (the only one when the video has a single track).
    var audioFormats: [AdaptiveFormat] = []
    /// Every audio track of the video (one entry per track; two or more means the viewer can choose).
    var audioTracks: [AudioTrackInfo] = []
    var maxHeight: Int = 0
    /// The "storyboards" of the video (preview frames for the seek bar), as the raw spec string; see `Storyboard`.
    var storyboardSpec: String = ""
    var fetchedAt: Date = Date()

    init(videoId: String) { self.videoId = videoId }

    var isPlayable: Bool { return hlsURL != nil || progressiveURL != nil || (videoURL != nil && audioURL != nil) }
}

/// Like / subscribe state of a video for the signed-in account (from the TV watch page).
struct AccountWatchState {
    var likeStatus: String = ""
    var subscribed: Bool?
    var channelId: String = ""
}

enum LikeStatus: String {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case none = "INDIFFERENT"
}

struct ShortEntry {
    var video: VideoItem
    var likes: String = ""
    var comments: String = ""
}

enum InnerTubeError: Error {
    case parse(String)
    case unplayable(String)
    /// "Sign in to confirm you're not a bot" – retried with a fresh visitor id.
    case botCheck(String)
    case http(Int)
    /// The API answered with an error object (code + message in the user's language).
    case api(Int, String)
    /// Needs a signed-in account.
    case authRequired
    case empty
}

extension InnerTubeError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .parse(let s): return s
        case .unplayable(let s): return s
        case .botCheck(let s): return s
        case .http(let c): return "HTTP \(c)"
        case .api(_, let m): return m
        case .authRequired: return "Sign in required"
        case .empty: return "No results"
        }
    }
}

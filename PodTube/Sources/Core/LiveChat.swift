import Foundation

// MARK: - Live chat
//
// The chat of a live stream is read with the WEB client: its watch page carries the chat (`conversationBar.liveChatRenderer`),
// the visionOS one does not, and the WEB client is the one that answers the chat polls (`live_chat/get_live_chat`). Only
// live streams are asked for it; replays (archived chats) are not supported.

/// The two views of a live chat: "Top chat" (the default) and "Live chat" (every message).
enum LiveChatMode {
    case top
    case all
}

/// One item of a live chat: a message, a Super Chat (paid, with the colours of its card), a Super Sticker, a membership
/// event or a gift. Other items (tickers, polls, banners, notices to the viewer) are not kept.
struct LiveChatMessage {
    enum Kind {
        case text, superChat, superSticker, membership, gift
    }

    /// A piece of a message. A standard emoji is its character; a channel emoji is its shortcut (":name:"), with the URL of
    /// its image when YouTube gives one.
    enum Run {
        case text(String)
        case emoji(text: String, imageURL: String?)
    }

    var id: String
    var kind: Kind = .text
    var author: String = ""
    var authorId: String = ""
    var avatar: String = ""
    var runs: [Run] = []
    /// Microseconds since 1970, as YouTube sends it.
    var timestampUsec: Int64 = 0
    var isOwner = false
    var isModerator = false
    var isMember = false
    var isVerified = false
    /// Super Chat / Super Sticker: the amount as shown ("¥500").
    var amount: String = ""
    /// Super Chat / Super Sticker card colours (ARGB, as YouTube sends them; nil when not given).
    var headerColor: UInt32?
    var bodyColor: UInt32?

    init(id: String) { self.id = id }

    /// The message as plain text (channel emoji by their shortcut).
    var plainText: String {
        var out = ""
        for run in runs {
            switch run {
            case .text(let s): out += s
            case .emoji(let t, _): out += t
            }
        }
        return out
    }
}

/// One poll of a live chat: what it brings, what it takes away, and the poll after it.
struct LiveChatPage {
    var messages: [LiveChatMessage] = []
    /// Items taken away by id: deleted messages, placeholders that were replaced.
    var removedIds: [String] = []
    /// Authors whose messages were all deleted (`channelId` of the author).
    var removedAuthorIds: [String] = []
    /// The token of the next poll. nil once YouTube gives none (the chat has ended).
    var continuation: String?
    /// The wait YouTube asks for before the next poll, in milliseconds (10 s in practice).
    var timeoutMs: Int?
    /// The chat mode the poll answered in (`LIVE_CHAT_FILTER_MODE_DEFAULT` for Top chat, `..._UNFILTERED` for Live chat).
    var filter: String = ""
}

/// When the next poll is made. YouTube asks for `timeoutMs` between polls (10 s); the chat panel polls sooner so that
/// messages do not wait long, and the preview card on the watch page polls less often.
enum LiveChatPolling {
    static let panelMaxSeconds = 3.0
    static let previewMaxSeconds = 8.0

    /// The wait in seconds: `serverMs` kept within 1.5 s ... 10 s, then capped at 3 s (panel open) or 8 s (preview).
    static func delay(serverMs: Int?, open: Bool) -> Double {
        let server = Double(serverMs ?? 10_000) / 1000
        let base = min(max(server, 1.5), 10)
        return min(base, open ? panelMaxSeconds : previewMaxSeconds)
    }
}

/// The first tokens of a live chat, one per mode. `all` is nil when its token cannot be made (then only Top chat is offered).
struct LiveChatTokens {
    var top: String
    var all: String?

    func token(for mode: LiveChatMode) -> String? {
        switch mode {
        case .top: return top
        case .all: return all
        }
    }
}

/// Makes the "Live chat" token from the "Top chat" one. The tokens are protobuf messages, base64 encoded and percent encoded
/// in the JSON. The chat mode is field 1 of the message in field 16 of the token: 4 is Top chat, 1 is Live chat (the server
/// then reports `LIVE_CHAT_FILTER_MODE_UNFILTERED`). The short tokens of the menu's "Live chat" item are refused by the poll,
/// so the mode is changed in the token of the watch page instead.
enum LiveChatToken {
    /// Field 16 of the token with the Top chat mode: field 1 = 4, then fields 3 to 7 as YouTube sends them.
    private static let topModeBody: [UInt8] = [0x08, 0x04, 0x18, 0x02, 0x20, 0x00, 0x28, 0x00, 0x30, 0x00, 0x38, 0x00]

    /// The token of the same chat in "Live chat" mode, or nil when the token has no Top chat mode to change.
    static func allMessages(fromTop token: String) -> String? {
        var text = token.removingPercentEncoding ?? token
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.hasSuffix("=") { text.removeLast() }
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard var bytes = Data(base64Encoded: text).map({ [UInt8]($0) }),
              let at = firstIndex(of: topModeBody, in: bytes) else { return nil }
        bytes[at + 1] = 0x01
        // the form the poll accepted in testing: standard base64 with only the padding percent encoded
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "%3D")
    }

    private static func firstIndex(of pattern: [UInt8], in bytes: [UInt8]) -> Int? {
        guard bytes.count >= pattern.count else { return nil }
        for i in 0...(bytes.count - pattern.count) where Array(bytes[i..<(i + pattern.count)]) == pattern {
            return i
        }
        return nil
    }
}

// MARK: - Parsing

extension Parse {

    /// The chat of a live stream, from the WEB watch page. nil when the video has no live chat: chat turned off, not live,
    /// or a replay (`isReplay`).
    static func liveChatTokens(_ root: JSON) -> LiveChatTokens? {
        let renderer = root["contents"]["twoColumnWatchNextResults"]["conversationBar"]["liveChatRenderer"]
        if !renderer.exists || renderer["isReplay"].bool == true { return nil }
        let top = renderer["continuations"][0]["reloadContinuationData"]["continuation"].stringValue
        if top.isEmpty { return nil }
        return LiveChatTokens(top: top, all: LiveChatToken.allMessages(fromTop: top))
    }

    /// One poll of a live chat (`live_chat/get_live_chat`).
    static func liveChat(_ root: JSON) -> LiveChatPage {
        var page = LiveChatPage()
        let chat = root["continuationContents"]["liveChatContinuation"]
        page.filter = chat["liveChatCurrentFilter"].stringValue
        for action in chat["actions"].array {
            let add = action["addChatItemAction"]["item"]
            if add.exists, let m = chatItem(add) { page.messages.append(m) }
            if action["replaceChatItemAction"].exists {
                let r = action["replaceChatItemAction"]
                let target = r["targetItemId"].stringValue
                if !target.isEmpty { page.removedIds.append(target) }
                if let m = chatItem(r["replacementItem"]) { page.messages.append(m) }
            }
            for key in ["removeChatItemAction", "markChatItemAsDeletedAction"] {
                let target = action[key]["targetItemId"].stringValue
                if !target.isEmpty { page.removedIds.append(target) }
            }
            let author = action["markChatItemsByAuthorAsDeletedAction"]["externalChannelId"].stringValue
            if !author.isEmpty { page.removedAuthorIds.append(author) }
        }
        // the poll after this one: any of the three kinds, each with the token and (usually) the wait
        if let c = chat["continuations"].array.first {
            for kind in ["invalidationContinuationData", "timedContinuationData", "reloadContinuationData"] {
                let data = c[kind]
                if !data.exists { continue }
                let token = data["continuation"].stringValue
                if !token.isEmpty {
                    page.continuation = token
                    page.timeoutMs = data["timeoutMs"].int
                    break
                }
            }
        }
        return page
    }

    /// One item of `addChatItemAction`. Items of other kinds give nil.
    private static func chatItem(_ item: JSON) -> LiveChatMessage? {
        if item["liveChatTextMessageRenderer"].exists {
            return chatMessage(item["liveChatTextMessageRenderer"], kind: .text)
        }
        if item["liveChatPaidMessageRenderer"].exists {
            let r = item["liveChatPaidMessageRenderer"]
            guard var m = chatMessage(r, kind: .superChat) else { return nil }
            m.headerColor = color(r["headerBackgroundColor"])
            m.bodyColor = color(r["bodyBackgroundColor"])
            return m
        }
        if item["liveChatPaidStickerRenderer"].exists {
            let r = item["liveChatPaidStickerRenderer"]
            guard var m = chatMessage(r, kind: .superSticker) else { return nil }
            m.bodyColor = color(r["backgroundColor"])
            return m
        }
        if item["liveChatMembershipItemRenderer"].exists {
            let r = item["liveChatMembershipItemRenderer"]
            guard var m = chatMessage(r, kind: .membership) else { return nil }
            if m.runs.isEmpty {
                let head = [r["headerPrimaryText"].textValue, r["headerSubtext"].textValue].filter { !$0.isEmpty }
                if !head.isEmpty { m.runs = [.text(head.joined(separator: " "))] }
            }
            return m
        }
        if item["giftMessageViewModel"].exists {
            // gifts of memberships come as a view model: its text and its author's name are plain strings
            let g = item["giftMessageViewModel"]
            let id = g["id"].stringValue
            if id.isEmpty { return nil }
            var m = LiveChatMessage(id: id)
            m.kind = .gift
            m.author = g["authorName"]["content"].stringValue.trimmingCharacters(in: .whitespaces)
            m.avatar = thumb(g["authorAvatar"]["avatarViewModel"]["image"], minWidth: 48)
            let text = g["text"]["content"].stringValue
            if !text.isEmpty { m.runs = [.text(text)] }
            return m
        }
        return nil
    }

    /// The fields that every kind of chat item shares (Super Chat and Super Sticker add their amount; the callers add colours).
    private static func chatMessage(_ r: JSON, kind: LiveChatMessage.Kind) -> LiveChatMessage? {
        let id = r["id"].stringValue
        if id.isEmpty { return nil }
        var m = LiveChatMessage(id: id)
        m.kind = kind
        m.author = r["authorName"].textValue
        m.authorId = r["authorExternalChannelId"].stringValue
        m.avatar = thumb(r["authorPhoto"], minWidth: 48)
        m.runs = runs(r["message"])
        m.timestampUsec = Int64(r["timestampUsec"].stringValue) ?? 0
        for badge in r["authorBadges"].array {
            let b = badge["liveChatAuthorBadgeRenderer"]
            if !b.exists { continue }
            switch b["icon"]["iconType"].stringValue {
            case "OWNER": m.isOwner = true
            case "MODERATOR": m.isModerator = true
            case "VERIFIED": m.isVerified = true
            default: break
            }
            // a membership badge is the channel's own image
            if b["customThumbnail"].exists { m.isMember = true }
        }
        if kind == .superChat || kind == .superSticker {
            m.amount = r["purchaseAmountText"].textValue
        }
        return m
    }

    /// The text of a message: plain runs and emoji. A channel emoji is written by its first shortcut.
    private static func runs(_ message: JSON) -> [LiveChatMessage.Run] {
        var out: [LiveChatMessage.Run] = []
        for run in message["runs"].array {
            let emoji = run["emoji"]
            if !emoji.exists {
                let t = run["text"].stringValue
                if !t.isEmpty { out.append(.text(t)) }
                continue
            }
            if emoji["isCustomEmoji"].bool == true {
                var shortcut = emoji["shortcuts"][0].stringValue
                if shortcut.isEmpty { shortcut = emoji["image"]["accessibility"]["accessibilityData"]["label"].stringValue }
                let url = thumb(emoji["image"], minWidth: 48)
                out.append(.emoji(text: shortcut, imageURL: url.isEmpty ? nil : url))
            } else {
                let character = emoji["emojiId"].stringValue
                if !character.isEmpty { out.append(.emoji(text: character, imageURL: nil)) }
            }
        }
        if out.isEmpty, message["simpleText"].exists {
            out.append(.text(message["simpleText"].stringValue))
        }
        return out
    }

    /// An ARGB colour as YouTube gives it (an integer, possibly negative when the alpha bit is set).
    private static func color(_ node: JSON) -> UInt32? {
        guard let v = node.int else { return nil }
        return UInt32(truncatingIfNeeded: v)
    }
}

// MARK: - Endpoints

extension InnerTube {

    /// The chat tokens of a live stream (nil when it has no live chat). Asked with the WEB client, which is the only one that
    /// carries the chat on the watch page.
    func liveChatInfo(videoId: String, _ done: @escaping Done<LiveChatTokens?>) {
        post("next", body: ["videoId": videoId], profile: Clients.web) { r in
            done(r.map { Parse.liveChatTokens($0) })
        }
    }

    /// One poll of a live chat: `token` is one of the tokens of `liveChatInfo`, or the continuation of the poll before.
    func liveChat(token: String, _ done: @escaping Done<LiveChatPage>) {
        post("live_chat/get_live_chat", body: ["continuation": token], profile: Clients.web) { r in
            done(r.map { Parse.liveChat($0) })
        }
    }
}

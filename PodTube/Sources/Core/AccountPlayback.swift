import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Playback as the signed-in account (TV client): members-only videos play this way when the account is a member.
/// The stream URLs of this client carry a signature / `n` challenge (solved by `SigSolver`) and only open after the
/// pre-roll ad time the response announces.
extension InnerTube {

    /// Signed in for real (not the demo / CI account).
    var canPlayAsAccount: Bool { return AuthSession.shared.isSignedIn && AccountDemo.responder == nil }

    /// Resolves streams as the signed-in account: the TV client's `player` (with the player script's signatureTimestamp),
    /// its stream challenges solved, ready after the announced pre-roll ad time. A refusal (e.g. not a member) fails with
    /// `InnerTubeError.unplayable` carrying YouTube's text. Completion on a background queue.
    func accountPlayback(videoId: String, _ done: @escaping Done<PlaybackInfo>) {
        PlayerScripts.shared.current { result in
            switch result {
            case .success(let player):
                let body: [String: Any] = [
                    "videoId": videoId,
                    "contentCheckOk": true,
                    "racyCheckOk": true,
                    "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS", "signatureTimestamp": player.signatureTimestamp]]
                ]
                self.postAuthed("player", body: body, profile: Clients.tvSamsung) { r in
                    switch r {
                    case .failure(let e):
                        done(.failure(e))
                    case .success(let json):
                        let received = Date()
                        if json["playabilityStatus"]["status"].stringValue != "OK" {
                            done(.failure(InnerTubeError.unplayable(AccountStreams.reason(json))))
                            return
                        }
                        var nList: [String] = []
                        var sList: [String] = []
                        func collect(_ formats: [JSON]) {
                            for f in formats {
                                if let c = AccountStreams.challenge(of: f) {
                                    if let n = c.n { nList.append(n) }
                                    if let s = c.s { sList.append(s) }
                                }
                            }
                        }
                        collect(json["streamingData"]["formats"].array)
                        collect(json["streamingData"]["adaptiveFormats"].array)
                        SigSolver.solve(player: player, n: nList, sig: sList) { r in
                            switch r {
                            case .failure(let e):
                                done(.failure(e))
                            case .success(let solved):
                                do {
                                    let info = try Parse.playback(json, videoId: videoId, streamURL: { AccountStreams.finalURL(of: $0, solved: solved) })
                                    let wait = AccountStreams.adWaitSeconds(json) - Date().timeIntervalSince(received)
                                    if wait > 0 {
                                        DispatchQueue.global().asyncAfter(deadline: .now() + wait + 0.5) { done(.success(info)) }
                                    } else {
                                        done(.success(info))
                                    }
                                } catch {
                                    done(.failure(error))
                                }
                            }
                        }
                    }
                }
            case .failure(let e):
                done(.failure(e))
            }
        }
    }
}

/// Reading of the signed-in player response: stream challenges, final URLs, refusal reason, pre-roll ad time.
enum AccountStreams {

    /// The URL of a format before solving, with its signature (`s`, put back as `sp`) and `n` challenges.
    struct Challenge {
        var base: String
        var s: String?
        var sp: String
        var n: String?
    }

    /// The challenges of a format (nil when it has neither `url` nor `signatureCipher`).
    static func challenge(of f: JSON) -> Challenge? {
        if let url = f["url"].string {
            return Challenge(base: url, s: nil, sp: "sig", n: valueOfN(in: url))
        }
        if let cipher = f["signatureCipher"].string {
            guard let items = URLComponents(string: "https://x/?" + cipher)?.queryItems,
                  let base = items.first(where: { $0.name == "url" })?.value,
                  let s = items.first(where: { $0.name == "s" })?.value else { return nil }
            let sp = items.first(where: { $0.name == "sp" })?.value ?? "signature"
            return Challenge(base: base, s: s, sp: sp, n: valueOfN(in: base))
        }
        return nil
    }

    /// The playable URL of a format with the solved challenges filled in (nil when a challenge is unsolved).
    static func finalURL(of f: JSON, solved: SolvedChallenges) -> String? {
        guard let c = challenge(of: f), var comps = URLComponents(string: c.base) else { return nil }
        var parts = (comps.percentEncodedQuery ?? "").split(separator: "&").map(String.init)
        parts = parts.filter { part in
            let name = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? part
            return name != "n" && !(c.s != nil && name == c.sp)
        }
        if let n = c.n { guard let v = solved.n[n] else { return nil }; parts.append("n=" + encode(v)) }
        if let s = c.s { guard let v = solved.sig[s] else { return nil }; parts.append(c.sp + "=" + encode(v)) }
        comps.percentEncodedQuery = parts.joined(separator: "&")
        return comps.url?.absoluteString
    }

    private static func encode(_ v: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
    }

    private static func valueOfN(in url: String) -> String? {
        return URLComponents(string: url)?.queryItems?.first(where: { $0.name == "n" })?.value
    }

    /// YouTube's text for a refused video (e.g. "join this channel…").
    static func reason(_ json: JSON) -> String {
        let ps = json["playabilityStatus"]
        let candidates = [
            ps["reason"].textValue,
            ps["errorScreen"]["playerErrorMessageRenderer"]["reason"].textValue,
            ps["errorScreen"]["playerErrorMessageRenderer"]["subreason"].textValue,
            ps["status"].stringValue
        ]
        return candidates.first(where: { !$0.isEmpty }) ?? "Playback error"
    }

    /// Seconds of pre-roll ads announced in the response: the stream URLs refuse requests (HTTP 403) until then.
    static func adWaitSeconds(_ json: JSON) -> Double {
        var total: Double = 0
        // (a) adPlacements
        for item in json["adPlacements"].array {
            if item["adPlacementRenderer"]["config"]["adPlacementConfig"]["kind"].stringValue == "AD_PLACEMENT_KIND_START" {
                let r = item["adPlacementRenderer"]["renderer"]["instreamVideoAdRenderer"]
                if r.exists { total += adDuration(of: r) }
            }
        }
        // (b) adSlots
        for item in json["adSlots"].array {
            if item["adSlotRenderer"]["adSlotMetadata"]["triggerEvent"].stringValue == "SLOT_TRIGGER_EVENT_BEFORE_CONTENT" {
                let rc = item["adSlotRenderer"]["fulfillmentContent"]["fulfilledLayout"]["playerBytesAdLayoutRenderer"]["renderingContent"]
                let r = rc["instreamVideoAdRenderer"]
                if r.exists { total += adDuration(of: r) }
                for l in rc["playerBytesSequentialLayoutRenderer"]["sequentialLayouts"].array {
                    let r2 = l["playerBytesAdLayoutRenderer"]["renderingContent"]["instreamVideoAdRenderer"]
                    if r2.exists { total += adDuration(of: r2) }
                }
            }
        }
        return total
    }

    private static func adDuration(of r: JSON) -> Double {
        if let skip = r["skipOffsetMilliseconds"].double {
            return skip / 1000
        }
        let vars = URLComponents(string: "https://x/?" + r["playerVars"].stringValue)?.queryItems ?? []
        if let v = vars.first(where: { $0.name == "length_seconds" })?.value, let seconds = Double(v) {
            return seconds
        }
        return 0
    }
}

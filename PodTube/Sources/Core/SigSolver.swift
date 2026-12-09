import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif

/// YouTube's TV player script (`tv-player-ias.js`), which the signature / n solver runs.
struct PlayerScript {
    let id: String               // 8 hex characters, e.g. "65ba00d2"
    let source: String           // the whole script (~2.7 MB)
    let signatureTimestamp: Int  // the script's signatureTimestamp, e.g. 20793
}

/// Caches the current player script and its signature timestamp on disk.
final class PlayerScripts {
    static let shared = PlayerScripts()
    private var cached: PlayerScript?
    private var checkedAt = Date.distantPast
    private let queue = DispatchQueue(label: "podtube.playerscript")

    private init() {}

    /// Returns the current player script, or fetches/reads it from disk; completion on the private queue.
    func current(_ done: @escaping Done<PlayerScript>) {
        queue.async {
            if let cached = self.cached, Date().timeIntervalSince(self.checkedAt) < 3600 {
                done(.success(cached))
                return
            }
            // 1. Find the player id from the iframe API.
            guard let iframeURL = URL(string: "https://www.youtube.com/iframe_api") else {
                done(.failure(InnerTubeError.parse("invalid iframe url")))
                return
            }
            let result = self.fetch(iframeURL)
            var foundId: String?
            if case .success(let data) = result {
                foundId = self.playerIdFrom(data)
            }
            guard let id = foundId else {
                if case .failure = result, let cached = self.cached {
                    done(.success(cached))
                } else {
                    done(.failure(InnerTubeError.parse("player id not found")))
                }
                return
            }
            // 2. Cached script for the same id.
            if let cached = self.cached, cached.id == id {
                self.checkedAt = Date()
                done(.success(cached))
                return
            }
            // 3. Read or fetch the script file on disk.
            let fileURL = self.directory().appendingPathComponent(id + ".js")
            var source: String?
            var downloaded = false
            if FileManager.default.fileExists(atPath: fileURL.path) {
                source = try? String(contentsOf: fileURL, encoding: .utf8)
            }
            if source == nil {
                guard let scriptURL = URL(string: "https://www.youtube.com/s/player/" + id + "/tv-player-ias.vflset/tv-player-ias.js") else {
                    done(.failure(InnerTubeError.parse("invalid script url")))
                    return
                }
                let result = self.fetch(scriptURL)
                switch result {
                case .success(let data):
                    source = String(data: data, encoding: .utf8)
                    downloaded = true
                case .failure(let e):
                    if let cached = self.cached {
                        done(.success(cached))
                    } else {
                        done(.failure(e))
                    }
                    return
                }
            }
            guard let source = source else {
                done(.failure(InnerTubeError.parse("player script unreadable")))
                return
            }
            // 4. Write the fresh script to disk (only when downloaded).
            if downloaded {
                try? FileManager.default.createDirectory(at: self.directory(), withIntermediateDirectories: true, attributes: nil)
                try? Data(source.utf8).write(to: fileURL, options: .atomic)
                // delete old players and their preprocessed copies
                let names = (try? FileManager.default.contentsOfDirectory(atPath: self.directory().path)) ?? []
                for name in names where !name.hasPrefix(id + ".") {
                    try? FileManager.default.removeItem(at: self.directory().appendingPathComponent(name))
                }
            }
            // 5. Parse signatureTimestamp from the source.
            let sts = self.signatureTimestampFrom(source, id: id)
            guard let sts = sts else {
                try? FileManager.default.removeItem(at: fileURL)
                done(.failure(InnerTubeError.parse("signatureTimestamp not found")))
                return
            }
            // 6. Remember and cache.
            SignatureTimestamp.remember(sts)
            let cached = PlayerScript(id: id, source: source, signatureTimestamp: sts)
            self.cached = cached
            self.checkedAt = Date()
            done(.success(cached))
        }
    }

    func directory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("PodTube-player")
    }

    private func fetch(_ url: URL) -> Result<Data, Error> {
        let sem = DispatchSemaphore(value: 0)
        var data: Result<Data, Error>?
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        Http.shared.send(request) { result in
            data = result
            sem.signal()
        }
        sem.wait()
        return data ?? .failure(InnerTubeError.parse("request failed"))
    }

    private func playerIdFrom(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let pattern = "player\\\\?/([0-9a-fA-F]{8})\\\\?/"
        let regex = try? NSRegularExpression(pattern: pattern, options: [])
        let range = NSRange(text.startIndex..., in: text)
        if let match = regex?.firstMatch(in: text, options: [], range: range) {
            let idRange = match.range(at: 1)
            if idRange.location != NSNotFound,
                let range = Range(idRange, in: text) {
                return String(text[range])
            }
        }
        return nil
    }

    private func signatureTimestampFrom(_ source: String, id: String) -> Int? {
        let pattern = "signatureTimestamp[=:](\\d+)"
        let regex = try? NSRegularExpression(pattern: pattern, options: [])
        let range = NSRange(source.startIndex..., in: source)
        if let match = regex?.firstMatch(in: source, options: [], range: range) {
            let nsRange = match.range(at: 1)
            if nsRange.location != NSNotFound,
                let range = Range(nsRange, in: source) {
                let s = String(source[range])
                return Int(s)
            }
        }
        return nil
    }
}

/// Solutions of the challenges, keyed by the challenge string.
struct SolvedChallenges {
    var n: [String: String] = [:]    // challenge -> solution
    var sig: [String: String] = [:]
}

/// Runs YouTube's player script through the bundled solver (PodTube/Solver/ytsolver.js) in JavaScriptCore.
enum SigSolver {
    private static let queue = DispatchQueue(label: "podtube.sigsolver")

    /// Solves the `n` and signature challenges of stream URLs with the player script.
    static func solve(player: PlayerScript, n: [String], sig: [String], _ done: @escaping Done<SolvedChallenges>) {
        let nList = removeDuplicates(n)
        let sigList = removeDuplicates(sig)
        if nList.isEmpty && sigList.isEmpty {
            done(.success(SolvedChallenges()))
            return
        }
        queue.async { done(SigSolver.solveNow(player: player, n: nList, sig: sigList)) }
    }

    private static func solveNow(player: PlayerScript, n: [String], sig: [String]) -> Result<SolvedChallenges, Error> {
        let requests = buildRequests(n: n, sig: sig)
        let preURL = PlayerScripts.shared.directory().appendingPathComponent(player.id + ".pre.js")
        if let pre = try? String(contentsOf: preURL, encoding: .utf8) {
            let input: [String: Any] = ["type": "preprocessed", "preprocessed_player": pre, "requests": requests]
            if case .success(let solved) = attempt(input, n: n, sig: sig, preURL: nil) { return .success(solved) }
            try? FileManager.default.removeItem(at: preURL)
        }
        let input: [String: Any] = ["type": "player", "player": player.source, "requests": requests, "output_preprocessed": true]
        return attempt(input, n: n, sig: sig, preURL: preURL)
    }

    private static func attempt(_ input: [String: Any], n: [String], sig: [String], preURL: URL?) -> Result<SolvedChallenges, Error> {
        guard let data = try? JSONSerialization.data(withJSONObject: input, options: []), let text = String(data: data, encoding: .utf8) else {
            return .failure(InnerTubeError.parse("solver: bad input"))
        }
        switch run(text) {
        case .failure(let e): return .failure(e)
        case .success(let output):
            let root = JSON.parse(Data(output.utf8))
            if root["type"].string != "result" {
                return .failure(InnerTubeError.parse("solver: " + (root["error"].string ?? "bad output")))
            }
            let responses = root["responses"].array
            let kinds = (n.isEmpty ? [] : ["n"]) + (sig.isEmpty ? [] : ["sig"])
            guard responses.count == kinds.count else { return .failure(InnerTubeError.parse("solver: missing responses")) }
            var solved = SolvedChallenges()
            for (i, kind) in kinds.enumerated() {
                let r = responses[i]
                if r["type"].string != "result" { return .failure(InnerTubeError.parse("solver: " + (r["error"].string ?? "error"))) }
                for (challenge, value) in r["data"].dict ?? [:] {
                    guard let s = value as? String else { continue }
                    if kind == "n" { solved.n[challenge] = s } else { solved.sig[challenge] = s }
                }
            }
            for c in n where solved.n[c] == nil { return .failure(InnerTubeError.parse("solver: n unsolved")) }
            for c in sig where solved.sig[c] == nil { return .failure(InnerTubeError.parse("solver: sig unsolved")) }
            if let preURL = preURL, let pre = root["preprocessed_player"].string {
                try? FileManager.default.createDirectory(at: preURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
                try? Data(pre.utf8).write(to: preURL, options: .atomic)
            }
            return .success(solved)
        }
    }

    private static func buildRequests(n: [String], sig: [String]) -> [[String: Any]] {
        var requests: [[String: Any]] = []
        if !n.isEmpty { requests.append(["type": "n", "challenges": n]) }
        if !sig.isEmpty { requests.append(["type": "sig", "challenges": sig]) }
        return requests
    }

    private static func removeDuplicates(_ list: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in list {
            if !seen.contains(s) { seen.insert(s); out.append(s) }
        }
        return out
    }

    #if canImport(JavaScriptCore)
    private static func run(_ input: String) -> Result<String, Error> {
        return autoreleasepool { () -> Result<String, Error> in
            guard let context = JSContext() else {
                return .failure(InnerTubeError.parse("JSContext is nil"))
            }
            var exception: String?
            context.exceptionHandler = { _, value in exception = value?.toString() ?? "exception" }
            guard let scriptURL = Bundle.main.url(forResource: "ytsolver", withExtension: "js"),
                  let script = try? String(contentsOf: scriptURL, encoding: .utf8) else {
                return .failure(InnerTubeError.parse("ytsolver.js missing"))
            }
            context.evaluateScript(script)
            if let e = exception { return .failure(InnerTubeError.parse("solver load: " + e)) }
            guard let fn = context.objectForKeyedSubscript("PodTubeSolve"), !fn.isUndefined else {
                return .failure(InnerTubeError.parse("PodTubeSolve not found"))
            }
            let result: JSValue? = fn.call(withArguments: [input])
            if let exception = exception {
                return .failure(InnerTubeError.parse("solver: " + exception))
            }
            guard let result = result, result.isString else {
                return .failure(InnerTubeError.parse("solver: unexpected result"))
            }
            return .success(result.toString())
        }
    }
    #else
    private static func run(_ input: String) -> Result<String, Error> {
        return .failure(InnerTubeError.parse("JavaScriptCore is not available"))
    }
    #endif
}

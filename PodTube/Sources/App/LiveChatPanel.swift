import UIKit

extension Notification.Name {
    /// The chat of a live stream changed (its messages or its state). The object is the `LiveChatSession`.
    static let liveChatChanged = Notification.Name("PodTubeLiveChatChanged")
}

// MARK: - Session

/// The chat of one live stream, read while its watch page is open. The latest message feeds the card on the page, and the
/// chat panel (while it is open) lists the messages kept here. Polls every few seconds (see `LiveChatPolling`).
final class LiveChatSession {
    enum State {
        case loading, live, ended, unavailable, failed
    }

    /// The most messages kept; the oldest go first.
    static let maxMessages = 250
    /// Failed requests in a row before the chat stops and waits for a retry.
    private static let maxFailures = 3

    let videoId: String
    private(set) var mode: LiveChatMode = .top
    private(set) var messages: [LiveChatMessage] = []
    private(set) var state: State = .loading
    /// The chat panel is open: the chat is polled sooner (see `LiveChatPolling`).
    var panelOpen = false {
        didSet {
            // a wait that is on its way is measured again with the new interval
            if panelOpen != oldValue, timer != nil {
                schedule(after: LiveChatPolling.delay(serverMs: serverMs, open: panelOpen))
            }
        }
    }

    private var tokens: LiveChatTokens?
    /// The token of the next poll.
    private var token: String?
    /// The interval YouTube asked for in the last poll, in milliseconds.
    private var serverMs: Int?
    private var failures = 0
    private var started = false
    /// A request is on its way (the tokens or a poll).
    private var busy = false
    /// The tokens are read again before the next poll (set after a failure).
    private var needsTokens = true
    private var timer: DispatchWorkItem?
    /// Bumped when the session stops or the mode changes: answers to older requests are dropped.
    private var generation = 0
    /// The app is in the background: no requests and no timer until it is in the foreground again.
    private var paused = false
    /// The observers of `observeAppState` (removed when the chat stops).
    private var appObservers: [NSObjectProtocol] = []

    init(videoId: String) { self.videoId = videoId }

    deinit {
        timer?.cancel()
        removeAppObservers()
    }

    /// What the chat says while it has no message to show (nil when it has some).
    var statusText: String? {
        switch state {
        case .loading: return L10n.t("livechat.loading")
        case .unavailable: return L10n.t("livechat.unavailable")
        case .failed: return L10n.t("livechat.loadFailed")
        case .ended: return L10n.t("livechat.ended")
        case .live: return messages.isEmpty ? L10n.t("livechat.empty") : nil
        }
    }

    func start() {
        guard !started else { return }
        started = true
        observeAppState()
        // a chat opened while the app is in the background waits for the foreground (a suspended app sends no requests)
        if UIApplication.shared.applicationState == .background {
            paused = true
            return
        }
        fetchTokens()
    }

    /// Ends the chat: no more requests, and the answers still on their way are dropped.
    func stop() {
        generation += 1
        timer?.cancel()
        timer = nil
        busy = false
        removeAppObservers()
    }

    /// Switches between Top chat and Live chat. The messages are read again in the other mode.
    func setMode(_ m: LiveChatMode) {
        guard m != mode, state != .unavailable else { return }
        mode = m
        messages = []
        state = .loading
        failures = 0
        generation += 1
        timer?.cancel()
        timer = nil
        busy = false
        if let t = tokens?.token(for: m) {
            token = t
            needsTokens = false
            poll()
        } else {
            fetchTokens()
        }
        changed()
    }

    /// Asks again after the chat failed (the row of the list, or the button of the panel).
    func retry() {
        guard state == .failed else { return }
        failures = 0
        state = .loading
        generation += 1
        busy = false
        fetchTokens()
        changed()
    }

    // MARK: App state

    /// The chat pauses while the app is in the background (no requests, no timer) and resumes in the foreground. The
    /// player's audio is not tied to this.
    private func observeAppState() {
        guard appObservers.isEmpty else { return }
        let center = NotificationCenter.default
        appObservers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.enteredBackground() })
        appObservers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.enteredForeground() })
    }

    private func removeAppObservers() {
        for o in appObservers { NotificationCenter.default.removeObserver(o) }
        appObservers = []
    }

    private func enteredBackground() {
        guard !paused else { return }
        paused = true
        // the answers still on their way are dropped: `token` still holds the continuation of the poll that was not answered
        generation += 1
        timer?.cancel()
        timer = nil
        busy = false
    }

    /// Resumes with a poll straight away. The continuation may have expired while the app was away: a poll that fails reads
    /// the tokens again (see `failed`).
    private func enteredForeground() {
        guard paused else { return }
        paused = false
        switch state {
        case .loading, .live:
            if needsTokens || token == nil { fetchTokens() } else { poll() }
        case .ended, .unavailable, .failed:
            break
        }
    }

    // MARK: Requests

    private func fetchTokens() {
        guard !busy, !paused, state != .ended, state != .unavailable else { return }
        busy = true
        let gen = generation
        InnerTube.shared.liveChatInfo(videoId: videoId) { [weak self] result in
            DispatchQueue.main.async { self?.handleTokens(result, gen: gen) }
        }
    }

    private func handleTokens(_ result: Result<LiveChatTokens?, Error>, gen: Int) {
        guard gen == generation else { return }
        busy = false
        switch result {
        case .success(nil):
            tokens = nil
            state = .unavailable
            changed()
        case .success(let found?):
            tokens = found
            needsTokens = false
            // without a Live chat token (its patch failed) the chat is read in Top chat
            if mode == .all && found.all == nil { mode = .top }
            token = found.token(for: mode)
            poll()
            changed()
        case .failure:
            failed()
        }
    }

    private func poll() {
        guard !busy, !paused, let t = token, state == .loading || state == .live else { return }
        busy = true
        let gen = generation
        InnerTube.shared.liveChat(token: t) { [weak self] result in
            DispatchQueue.main.async { self?.handlePoll(result, gen: gen) }
        }
    }

    private func handlePoll(_ result: Result<LiveChatPage, Error>, gen: Int) {
        guard gen == generation else { return }
        busy = false
        switch result {
        case .success(let page):
            failures = 0
            serverMs = page.timeoutMs
            var changedNow = false
            if state == .loading {
                state = .live
                changedNow = true
            }
            if !page.removedIds.isEmpty {
                messages.removeAll { page.removedIds.contains($0.id) }
                changedNow = true
            }
            if !page.removedAuthorIds.isEmpty {
                messages.removeAll { page.removedAuthorIds.contains($0.authorId) }
                changedNow = true
            }
            if !page.messages.isEmpty {
                messages.append(contentsOf: page.messages)
                changedNow = true
            }
            if messages.count > LiveChatSession.maxMessages {
                messages.removeFirst(messages.count - LiveChatSession.maxMessages)
            }
            guard let next = page.continuation else {
                // no poll after this one: the chat has ended
                state = .ended
                changed()
                return
            }
            token = next
            if changedNow { changed() }
            schedule(after: LiveChatPolling.delay(serverMs: page.timeoutMs, open: panelOpen))
        case .failure:
            failed()
        }
    }

    /// A request failed: the tokens are read again and the poll is tried once more, a little later. After a few failures in a
    /// row the chat waits for a retry.
    private func failed() {
        failures += 1
        needsTokens = true
        if failures >= LiveChatSession.maxFailures {
            timer?.cancel()
            timer = nil
            state = .failed
            changed()
            return
        }
        schedule(after: 2 * Double(failures))
    }

    private func schedule(after seconds: Double) {
        guard !paused else { return }
        timer?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.timerFired() }
        timer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func timerFired() {
        timer = nil
        if needsTokens { fetchTokens() } else { poll() }
    }

    private func changed() {
        NotificationCenter.default.post(name: .liveChatChanged, object: self)
    }
}

// MARK: - Cell

/// One message of the chat: the picture and the name of the author (with the badge of the highest role), then the text. A
/// Super Chat or a Super Sticker is a card in the colours it was bought with, with its amount on top.
final class LiveChatCell: UITableViewCell {
    static let reuseId = "LiveChatCell"
    private static let amountHeight: CGFloat = 28
    private static let nameFont = Theme.font(12, .medium)
    private static let badgeFont = Theme.font(10, .bold)

    private let card = UIView()
    private let amountLabel = UILabel()
    private let avatar = UIImageView()
    private let nameLabel = UILabel()
    private let badgeLabel = UILabel()
    private let textLabelView = UILabel()
    private var message: LiveChatMessage?

    private static func isPaid(_ m: LiveChatMessage) -> Bool {
        return m.kind == .superChat || m.kind == .superSticker
    }

    /// Where the name row starts: a card has its amount on top, and the message inside it is indented.
    private static func nameTop(_ m: LiveChatMessage) -> CGFloat {
        return isPaid(m) ? 4 + amountHeight + 8 : 6
    }

    private static func textX(_ m: LiveChatMessage) -> CGFloat {
        return (isPaid(m) ? 18 : 12) + 24 + 8
    }

    private static func textWidth(_ m: LiveChatMessage, _ width: CGFloat) -> CGFloat {
        return max(0, width - textX(m) - (isPaid(m) ? 18 : 12))
    }

    /// The text of a message. A Super Sticker has none, so it is named.
    private static func displayText(_ m: LiveChatMessage) -> String {
        if m.kind == .superSticker && m.plainText.isEmpty { return L10n.t("livechat.sticker") }
        return m.plainText
    }

    static func height(for m: LiveChatMessage, width: CGFloat) -> CGFloat {
        let th = TextMetrics.height(displayText(m), font: Theme.font(14), width: textWidth(m, width), maxLines: 0)
        return nameTop(m) + 16 + 2 + th + (isPaid(m) ? 14 : 8)
    }

    /// The badge of the highest role (owner, then moderator, then member). Other viewers have none.
    private static func badge(_ m: LiveChatMessage) -> (title: String, color: UIColor, text: UIColor)? {
        if m.isOwner {
            return (L10n.t("livechat.badge.owner"), UIColor(red: 1.0, green: 0.84, blue: 0.0, alpha: 1), UIColor.black)
        }
        if m.isModerator {
            return (L10n.t("livechat.badge.moderator"), UIColor(red: 0.37, green: 0.52, blue: 0.95, alpha: 1), UIColor.white)
        }
        if m.isMember {
            return (L10n.t("livechat.badge.member"), UIColor(red: 0.17, green: 0.65, blue: 0.25, alpha: 1), UIColor.white)
        }
        return nil
    }

    /// An ARGB colour as YouTube sends it. The card is opaque, so the alpha is not used.
    private static func color(_ argb: UInt32) -> UIColor {
        return UIColor(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                       blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    }

    /// Black or white, whichever reads better on `background`.
    private static func contrast(on background: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        background.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6 ? UIColor(white: 0.06, alpha: 1) : .white
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        card.layer.cornerRadius = 8
        card.clipsToBounds = true
        amountLabel.font = Theme.font(13, .bold)
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        nameLabel.font = LiveChatCell.nameFont
        badgeLabel.font = LiveChatCell.badgeFont
        badgeLabel.textAlignment = .center
        badgeLabel.layer.cornerRadius = 3
        badgeLabel.clipsToBounds = true
        textLabelView.font = Theme.font(14)
        textLabelView.numberOfLines = 0
        card.addSubview(amountLabel)
        // the card goes first: it is behind the rest
        contentView.addSubviews([card, avatar, nameLabel, badgeLabel, textLabelView])
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ m: LiveChatMessage) {
        message = m
        let paid = LiveChatCell.isPaid(m)
        var textColor = Theme.text
        var nameColor = Theme.secondaryText
        if paid {
            let body = m.bodyColor.map { LiveChatCell.color($0) } ?? Theme.surface
            let head = m.headerColor.map { LiveChatCell.color($0) } ?? body
            card.backgroundColor = body
            amountLabel.backgroundColor = head
            amountLabel.textColor = LiveChatCell.contrast(on: head)
            amountLabel.text = m.amount
            textColor = LiveChatCell.contrast(on: body)
            nameColor = textColor.withAlphaComponent(0.75)
        }
        card.isHidden = !paid
        amountLabel.isHidden = !paid
        nameLabel.text = m.author
        nameLabel.textColor = nameColor
        if let b = LiveChatCell.badge(m) {
            badgeLabel.text = " \(b.title) "
            badgeLabel.backgroundColor = b.color
            badgeLabel.textColor = b.text
            badgeLabel.isHidden = false
        } else {
            badgeLabel.isHidden = true
        }
        textLabelView.text = LiveChatCell.displayText(m)
        textLabelView.textColor = textColor
        avatar.backgroundColor = Theme.surfaceHigh
        avatar.setRemote(m.avatar, maxPixel: 48, fade: false)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let m = message else { return }
        let w = contentView.bounds.width
        let paid = LiveChatCell.isPaid(m)
        let top = LiveChatCell.nameTop(m)
        let tx = LiveChatCell.textX(m)
        let tw = LiveChatCell.textWidth(m, w)
        card.frame = CGRect(x: 8, y: 4, width: w - 16, height: max(0, contentView.bounds.height - 8))
        amountLabel.frame = CGRect(x: 0, y: 0, width: card.bounds.width, height: LiveChatCell.amountHeight)
        avatar.frame = CGRect(x: tx - 32, y: top, width: 24, height: 24)
        avatar.layer.cornerRadius = 12
        // the name, then the badge after it (when there is one)
        var badgeW: CGFloat = 0
        if !badgeLabel.isHidden {
            badgeW = ceil(((badgeLabel.text ?? "") as NSString).size(withAttributes: [.font: LiveChatCell.badgeFont]).width) + 8
        }
        let nameFull = ceil(((nameLabel.text ?? "") as NSString).size(withAttributes: [.font: LiveChatCell.nameFont]).width)
        let room = max(0, w - tx - (paid ? 18 : 12) - (badgeW > 0 ? badgeW + 6 : 0))
        let nameW = min(nameFull, room)
        nameLabel.frame = CGRect(x: tx, y: top, width: nameW, height: 16)
        badgeLabel.frame = CGRect(x: tx + nameW + 6, y: top + 1, width: badgeW, height: 14)
        let th = TextMetrics.height(textLabelView.text ?? "", font: Theme.font(14), width: tw, maxLines: 0)
        textLabelView.frame = CGRect(x: tx, y: top + 18, width: tw, height: th)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatar.image = nil
    }
}

// MARK: - Panel

/// The chat panel over the watch page, where the comments are: Top chat or Live chat (switched in its header), with the
/// messages as they come in. The list follows the newest message until the viewer scrolls up; a button brings it back.
final class LiveChatViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let headerBar = UIView()
    private let titleLabel = UILabel()
    private let closeButton = IconButton(icon: "close", size: 22)
    private let modes = ChipBar()
    private let divider = UIView()
    private let table = UITableView(frame: .zero, style: .plain)
    private let stateView = StateView()
    private let jumpButton = UIButton(type: .custom)

    private let session: LiveChatSession
    /// The list follows the newest message. Scrolling up stops that; scrolling back to the bottom (or the button) starts it again.
    private var followsLatest = true
    /// The width the row heights were measured for (they depend on it).
    private var laidOutWidth: CGFloat = 0
    /// Called when the close button is tapped.
    var onClose: (() -> Void)?

    /// The row after the last message: the end of the chat, or a read that failed (tapping that row asks again).
    private enum Footer { case hidden, ended, failed }

    init(session: LiveChatSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        titleLabel.text = L10n.t("livechat.title")
        titleLabel.font = Theme.font(16, .bold)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        modes.setTitles([L10n.t("livechat.top"), L10n.t("livechat.all")], selected: session.mode == .all ? 1 : 0)
        modes.onSelect = { [weak self] i in self?.session.setMode(i == 1 ? .all : .top) }
        table.dataSource = self
        table.delegate = self
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.estimatedRowHeight = 0
        table.register(LiveChatCell.self, forCellReuseIdentifier: LiveChatCell.reuseId)
        table.register(MessageCell.self, forCellReuseIdentifier: MessageCell.reuseId)
        if #available(iOS 11.0, *) { table.contentInsetAdjustmentBehavior = .never }
        jumpButton.setTitle(L10n.t("livechat.jumpToLatest"), for: .normal)
        jumpButton.titleLabel?.font = Theme.font(13, .medium)
        jumpButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        jumpButton.layer.cornerRadius = 14
        jumpButton.isHidden = true
        jumpButton.addTarget(self, action: #selector(jumpTapped), for: .touchUpInside)
        headerBar.addSubviews([titleLabel, closeButton, modes, divider])
        view.addSubviews([table, headerBar, jumpButton, stateView])
        stateView.isHidden = true
        stateView.onAction = { [weak self] in self?.session.retry() }
        applyTheme()
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .themeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(sessionChanged), name: .liveChatChanged,
                                               object: session)
        reloadChat()
    }

    @objc private func applyTheme() {
        view.backgroundColor = Theme.background
        headerBar.backgroundColor = Theme.background
        titleLabel.textColor = Theme.text
        divider.backgroundColor = Theme.divider
        jumpButton.backgroundColor = Theme.chipSelectedBackground
        jumpButton.setTitleColor(Theme.chipSelectedText, for: .normal)
        table.reloadData()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let titleH: CGFloat = 52
        let barH: CGFloat = titleH + 40
        headerBar.frame = CGRect(x: 0, y: 0, width: w, height: barH)
        titleLabel.sizeToFit()
        titleLabel.frame = CGRect(x: 16, y: 0, width: titleLabel.frame.width, height: titleH)
        closeButton.frame = CGRect(x: w - 48, y: 4, width: 44, height: 44)
        modes.frame = CGRect(x: 0, y: titleH, width: w, height: 40)
        divider.frame = CGRect(x: 0, y: barH - 0.5, width: w, height: 0.5)
        table.frame = CGRect(x: 0, y: barH, width: w, height: max(0, view.bounds.height - barH))
        stateView.frame = table.frame
        jumpButton.sizeToFit()
        jumpButton.frame.origin = CGPoint(x: (w - jumpButton.frame.width) / 2,
                                          y: table.frame.maxY - jumpButton.frame.height - 12)
        if table.bounds.width != laidOutWidth {
            // the rows are measured again for the new width
            laidOutWidth = table.bounds.width
            table.reloadData()
            table.layoutIfNeeded()
        }
        if followsLatest { scrollToLatest(animated: false) }
    }

    @objc private func closeTapped() { onClose?() }

    @objc private func sessionChanged() { reloadChat() }

    @objc private func jumpTapped() {
        followsLatest = true
        scrollToLatest(animated: true)
        updateJumpButton()
    }

    /// Redraws the list from the session. While the list follows the newest message it stays at the bottom; otherwise the
    /// viewer keeps the place they read (the distance from the bottom stays the same).
    private func reloadChat() {
        let index = session.mode == .all ? 1 : 0
        if modes.selectedIndex != index { modes.select(index) }
        let distance = table.bounds.height > 0 ? distanceFromBottom() : 0
        table.reloadData()
        table.layoutIfNeeded()
        if followsLatest || table.bounds.height == 0 {
            scrollToLatest(animated: false)
        } else {
            table.contentOffset = CGPoint(x: 0, y: max(0, table.contentSize.height - table.bounds.height - distance))
        }
        updateStateView()
        updateJumpButton()
    }

    private func distanceFromBottom() -> CGFloat {
        return table.contentSize.height - table.bounds.height - table.contentOffset.y
    }

    private func scrollToLatest(animated: Bool) {
        let rows = table.numberOfRows(inSection: 0)
        guard rows > 0, table.bounds.height > 0 else { return }
        table.scrollToRow(at: IndexPath(row: rows - 1, section: 0), at: .bottom, animated: animated)
    }

    private var footer: Footer {
        switch session.state {
        case .ended: return .ended
        case .failed: return .failed
        case .loading, .live, .unavailable: return .hidden
        }
    }

    /// What the panel shows in place of the list while there are no messages.
    private func updateStateView() {
        guard session.messages.isEmpty else {
            stateView.hide()
            return
        }
        switch session.state {
        case .loading:
            stateView.showLoading()
        case .live:
            stateView.show(icon: "info", title: L10n.t("livechat.empty"))
        case .ended:
            stateView.show(icon: "info", title: L10n.t("livechat.ended"))
        case .unavailable:
            stateView.show(icon: "info", title: L10n.t("livechat.unavailable"))
        case .failed:
            stateView.show(icon: "cloud_off", title: L10n.t("common.error"), button: L10n.t("common.retry"))
        }
    }

    private func updateJumpButton() {
        jumpButton.isHidden = followsLatest || session.messages.isEmpty
    }

    // MARK: Scrolling

    /// The viewer's own scrolling decides whether the list follows the newest message: up stops it, back at the bottom starts it.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.isTracking || scrollView.isDecelerating else { return }
        followsLatest = distanceFromBottom() < 24
        updateJumpButton()
    }

    // MARK: Table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return session.messages.count + (footer == .hidden ? 0 : 1)
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.row < session.messages.count {
            return LiveChatCell.height(for: session.messages[indexPath.row], width: tableView.bounds.width)
        }
        return 44
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row < session.messages.count {
            let cell = tableView.dequeueReusableCell(withIdentifier: LiveChatCell.reuseId, for: indexPath) as! LiveChatCell
            cell.configure(session.messages[indexPath.row])
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: MessageCell.reuseId, for: indexPath) as! MessageCell
        cell.configure(footer == .failed ? L10n.t("livechat.loadFailed") : L10n.t("livechat.ended"))
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if footer == .failed && indexPath.row >= session.messages.count { session.retry() }
    }
}

import UIKit

final class CommentCell: UITableViewCell {
    static let reuseId = "CommentCell"

    /// A top-level comment; a reply (indented, with a smaller avatar); or the comment whose replies are open (the first row
    /// of the replies page, on a tinted background).
    enum Kind { case comment, reply, parent }

    private let avatar = UIImageView()
    private let nameLabel = UILabel()
    private let textLabelView = UILabel()
    private let likeIcon = UIImageView(image: Icons.image("thumb_up_outline", size: 16))
    private let likesLabel = UILabel()
    private let repliesLabel = UILabel()
    private let repliesChevron = UIImageView(image: Icons.image("expand_more", size: 16))
    private let repliesButton = UIButton(type: .custom)
    private var comment: Comment?
    private var kind: Kind = .comment
    /// The "N 件の返信" button was tapped: the replies of this comment are to be shown.
    var onReplies: ((Comment) -> Void)?

    /// Left edge and size of the avatar. Replies are indented and have smaller avatars.
    private static func avatarFrame(_ kind: Kind) -> (x: CGFloat, size: CGFloat) {
        return kind == .reply ? (x: 40, size: 28) : (x: 16, size: 36)
    }

    /// Where the name and the text start.
    private static func textX(_ kind: Kind) -> CGFloat {
        let a = avatarFrame(kind)
        return a.x + a.size + 12
    }

    private static func textWidth(_ cellWidth: CGFloat, _ kind: Kind) -> CGFloat {
        return cellWidth - textX(kind) - 16
    }

    /// Only a top-level comment whose replies can be opened has the "N 件の返信" button.
    private static func showsReplies(_ c: Comment, _ kind: Kind) -> Bool {
        return kind == .comment && c.replyCount > 0 && c.repliesToken != nil
    }

    static func height(for c: Comment, width: CGFloat, kind: Kind = .comment) -> CGFloat {
        let th = TextMetrics.height(c.text, font: Theme.font(14), width: textWidth(width, kind), maxLines: 0)
        return 32 + th + 8 + 20 + 8 + (showsReplies(c, kind) ? 32 : 0)
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        nameLabel.font = Theme.font(12, .medium)
        textLabelView.font = Theme.font(14)
        textLabelView.numberOfLines = 0
        likesLabel.font = Theme.font(12)
        repliesLabel.font = Theme.font(13, .medium)
        repliesButton.addTarget(self, action: #selector(repliesTapped), for: .touchUpInside)
        // the button goes last: it covers the label and the chevron
        contentView.addSubviews([avatar, nameLabel, textLabelView, likeIcon, likesLabel, repliesLabel, repliesChevron, repliesButton])
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ c: Comment, kind: Kind = .comment) {
        comment = c
        self.kind = kind
        backgroundColor = kind == .parent ? Theme.surface : .clear
        avatar.backgroundColor = kind == .parent ? Theme.surfaceHigh : Theme.surface
        avatar.setRemote(c.avatar, maxPixel: 96, fade: false)
        var head = c.author
        if !c.published.isEmpty { head += " · " + c.published }
        nameLabel.text = head
        nameLabel.textColor = Theme.secondaryText
        textLabelView.text = c.text
        textLabelView.textColor = Theme.text
        likeIcon.tintColor = Theme.secondaryText
        likesLabel.text = c.likes
        likesLabel.textColor = Theme.secondaryText
        let replies = CommentCell.showsReplies(c, kind)
        repliesLabel.text = replies ? L10n.t("comments.replies", "\(c.replyCount)") : nil
        repliesLabel.textColor = Theme.link
        repliesLabel.isHidden = !replies
        repliesChevron.tintColor = Theme.link
        repliesChevron.isHidden = !replies
        repliesButton.isHidden = !replies
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let a = CommentCell.avatarFrame(kind)
        let tx = CommentCell.textX(kind)
        let tw = CommentCell.textWidth(w, kind)
        avatar.frame = CGRect(x: a.x, y: 12, width: a.size, height: a.size)
        avatar.layer.cornerRadius = a.size / 2
        nameLabel.frame = CGRect(x: tx, y: 12, width: tw, height: 16)
        let th = TextMetrics.height(comment?.text ?? "", font: Theme.font(14), width: tw, maxLines: 0)
        textLabelView.frame = CGRect(x: tx, y: 32, width: tw, height: th)
        let y = textLabelView.frame.maxY + 8
        likeIcon.frame = CGRect(x: tx, y: y + 2, width: 16, height: 16)
        likesLabel.frame = CGRect(x: tx + 22, y: y, width: 100, height: 20)
        let ry = y + 24
        let lw = min(tw - 20, ceil(repliesLabel.sizeThatFits(CGSize(width: tw, height: 28)).width))
        repliesLabel.frame = CGRect(x: tx, y: ry, width: lw, height: 28)
        repliesChevron.frame = CGRect(x: tx + lw + 2, y: ry + 6, width: 16, height: 16)
        repliesButton.frame = CGRect(x: tx - 6, y: ry, width: lw + 36, height: 28)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatar.image = nil
    }

    @objc private func repliesTapped() {
        guard let c = comment else { return }
        onReplies?(c)
    }
}

/// One line of text in a list (the end of the replies, or a page that failed: tapping that row asks again).
final class MessageCell: UITableViewCell {
    static let reuseId = "MessageCell"
    private let label = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        label.font = Theme.font(13)
        label.textAlignment = .center
        label.numberOfLines = 0
        contentView.addSubview(label)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ text: String) {
        label.text = text
        label.textColor = Theme.secondaryText
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds.insetBy(dx: 16, dy: 8)
    }
}

/// Comments panel that slides over the related list of the watch page.
final class CommentsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let headerBar = UIView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let sortButton = IconButton(icon: "swap_vert", size: 22)
    private let closeButton = IconButton(icon: "close", size: 22)
    private let divider = UIView()
    private let table = UITableView(frame: .zero, style: .plain)
    private let stateView = StateView()

    private var comments: [Comment] = []
    private var continuation: String?
    private var loading = false
    private var generation = 0
    private let sortTokens: [(title: String, token: String)]
    private var currentSort = 0
    private let firstToken: String
    private let countText: String
    /// The replies of a comment, shown over this panel; the comments underneath keep their scroll position.
    private var repliesVC: RepliesViewController?
    var onClose: (() -> Void)?

    init(token: String, sortTokens: [(title: String, token: String)], countText: String, firstPage: CommentPage?) {
        self.firstToken = token
        self.sortTokens = sortTokens
        self.countText = countText
        super.init(nibName: nil, bundle: nil)
        if let p = firstPage {
            comments = p.comments
            continuation = p.continuation
        }
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        titleLabel.text = L10n.t("comments.title")
        titleLabel.font = Theme.font(16, .bold)
        countLabel.text = countText
        countLabel.font = Theme.font(13)
        sortButton.addTarget(self, action: #selector(sortTapped), for: .touchUpInside)
        sortButton.isHidden = sortTokens.count < 2
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        table.dataSource = self
        table.delegate = self
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.estimatedRowHeight = 0
        table.register(CommentCell.self, forCellReuseIdentifier: CommentCell.reuseId)
        table.register(LoadingCell.self, forCellReuseIdentifier: LoadingCell.reuseId)
        if #available(iOS 11.0, *) { table.contentInsetAdjustmentBehavior = .never }
        headerBar.addSubviews([titleLabel, countLabel, sortButton, closeButton, divider])
        view.addSubviews([table, headerBar, stateView])
        stateView.isHidden = true
        stateView.onAction = { [weak self] in self?.loadFirst() }
        applyTheme()
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .themeChanged, object: nil)
        if comments.isEmpty { loadFirst() }
    }

    @objc private func applyTheme() {
        view.backgroundColor = Theme.background
        headerBar.backgroundColor = Theme.background
        titleLabel.textColor = Theme.text
        countLabel.textColor = Theme.secondaryText
        divider.backgroundColor = Theme.divider
        table.reloadData()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let barH: CGFloat = 52
        headerBar.frame = CGRect(x: 0, y: 0, width: w, height: barH)
        titleLabel.sizeToFit()
        titleLabel.frame = CGRect(x: 16, y: 0, width: titleLabel.frame.width, height: barH)
        countLabel.sizeToFit()
        countLabel.frame = CGRect(x: titleLabel.frame.maxX + 8, y: 0, width: countLabel.frame.width, height: barH)
        closeButton.frame = CGRect(x: w - 48, y: 4, width: 44, height: 44)
        sortButton.frame = CGRect(x: w - 96, y: 4, width: 44, height: 44)
        divider.frame = CGRect(x: 0, y: barH - 0.5, width: w, height: 0.5)
        table.frame = CGRect(x: 0, y: barH, width: w, height: view.bounds.height - barH)
        stateView.frame = table.frame
        repliesVC?.view.frame = view.bounds
    }

    @objc private func closeTapped() { onClose?() }

    @objc private func sortTapped() {
        var acts: [SheetAction] = []
        for (i, s) in sortTokens.enumerated() {
            acts.append(SheetAction(title: s.title, checked: i == currentSort) { [weak self] in
                guard let self = self else { return }
                self.currentSort = i
                self.comments = []
                self.continuation = nil
                self.table.reloadData()
                self.fetch(token: s.token, reset: true)
            })
        }
        SheetView.show(actions: acts)
    }

    private func loadFirst() {
        comments = []
        continuation = nil
        table.reloadData()
        fetch(token: firstToken, reset: true)
    }

    private func fetch(token: String, reset: Bool) {
        if loading { return }
        loading = true
        generation += 1
        let gen = generation
        if comments.isEmpty { stateView.showLoading() }
        InnerTube.shared.comments(token: token) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else { return }
                self.loading = false
                switch result {
                case .success(let page):
                    self.comments.append(contentsOf: page.comments)
                    self.continuation = page.continuation
                    if self.comments.isEmpty {
                        self.stateView.show(icon: "info", title: L10n.t("comments.empty"))
                    } else {
                        self.stateView.hide()
                    }
                case .failure(let e):
                    if self.comments.isEmpty {
                        self.stateView.show(icon: "cloud_off", title: L10n.t("common.error"), detail: e.localizedDescription,
                                            button: L10n.t("common.retry"))
                    }
                    self.continuation = nil
                }
                self.table.reloadData()
            }
        }
    }

    /// Opens the replies of `c` over this panel. Its back button closes them again (see `closeReplies`).
    private func openReplies(_ c: Comment) {
        guard let token = c.repliesToken else { return }
        closeReplies()
        let vc = RepliesViewController(thread: c, token: token)
        vc.onBack = { [weak self] in self?.closeReplies() }
        addChild(vc)
        view.addSubview(vc.view)
        vc.view.frame = view.bounds
        vc.didMove(toParent: self)
        repliesVC = vc
        vc.view.alpha = 0
        UIView.animate(withDuration: 0.2) { vc.view.alpha = 1 }
    }

    /// Takes the replies away; answers still on their way to them are dropped.
    private func closeReplies() {
        guard let vc = repliesVC else { return }
        repliesVC = nil
        vc.stop()
        vc.willMove(toParent: nil)
        vc.view.removeFromSuperview()
        vc.removeFromParent()
    }

    /// CI screenshot helper (see DebugRoutes): opens the replies of the first comment that has some, once the comments are in.
    func debugOpenFirstReplies(attempt: Int = 0) {
        if let c = comments.first(where: { $0.repliesToken != nil && $0.replyCount > 0 }) {
            openReplies(c)
        } else if attempt < 10 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.debugOpenFirstReplies(attempt: attempt + 1)
            }
        }
    }

    // MARK: Table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return comments.count + (continuation != nil ? 1 : 0)
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.row >= comments.count { return 56 }
        return CommentCell.height(for: comments[indexPath.row], width: tableView.bounds.width)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row >= comments.count {
            let cell = tableView.dequeueReusableCell(withIdentifier: LoadingCell.reuseId, for: indexPath) as! LoadingCell
            cell.start()
            if let t = continuation {
                DispatchQueue.main.async { self.fetch(token: t, reset: false) }
            }
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: CommentCell.reuseId, for: indexPath) as! CommentCell
        cell.configure(comments[indexPath.row])
        cell.onReplies = { [weak self] c in self?.openReplies(c) }
        return cell
    }
}

/// The replies of one comment (Android YouTube's replies page), shown over the comments panel: the comment on top on a
/// tinted background, then its replies. More replies are asked for when the list reaches its end.
final class RepliesViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let headerBar = UIView()
    private let titleLabel = UILabel()
    private let backButton = IconButton(icon: "arrow_back", size: 22)
    private let divider = UIView()
    private let table = UITableView(frame: .zero, style: .plain)

    private let thread: Comment
    private var replies: [Comment] = []
    /// The token of the next page: the replies panel's `params` at first, then the continuation of the page before.
    /// nil once every reply has been loaded.
    private var nextToken: String?
    private var firstPageLoaded = false
    private var loading = false
    private var failed = false
    private var closed = false

    /// The row after the last reply: a spinner while a page comes, a message when there are no replies or a page failed.
    private enum Footer { case hidden, loading, failed, empty }

    /// Called when the back button is tapped.
    var onBack: (() -> Void)?

    init(thread: Comment, token: String) {
        self.thread = thread
        self.nextToken = token
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        titleLabel.text = L10n.t("comments.repliesTitle")
        titleLabel.font = Theme.font(16, .bold)
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        table.dataSource = self
        table.delegate = self
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.estimatedRowHeight = 0
        table.register(CommentCell.self, forCellReuseIdentifier: CommentCell.reuseId)
        table.register(LoadingCell.self, forCellReuseIdentifier: LoadingCell.reuseId)
        table.register(MessageCell.self, forCellReuseIdentifier: MessageCell.reuseId)
        if #available(iOS 11.0, *) { table.contentInsetAdjustmentBehavior = .never }
        headerBar.addSubviews([titleLabel, backButton, divider])
        view.addSubviews([table, headerBar])
        applyTheme()
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .themeChanged, object: nil)
        fetchNext()
    }

    @objc private func applyTheme() {
        view.backgroundColor = Theme.background
        headerBar.backgroundColor = Theme.background
        titleLabel.textColor = Theme.text
        divider.backgroundColor = Theme.divider
        table.reloadData()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let barH: CGFloat = 52
        headerBar.frame = CGRect(x: 0, y: 0, width: w, height: barH)
        backButton.frame = CGRect(x: 4, y: 4, width: 44, height: 44)
        titleLabel.sizeToFit()
        titleLabel.frame = CGRect(x: backButton.frame.maxX + 8, y: 0, width: titleLabel.frame.width, height: barH)
        divider.frame = CGRect(x: 0, y: barH - 0.5, width: w, height: 0.5)
        table.frame = CGRect(x: 0, y: barH, width: w, height: view.bounds.height - barH)
    }

    @objc private func backTapped() { onBack?() }

    /// Called when the replies are taken away: answers that come later are dropped.
    func stop() { closed = true }

    private var footer: Footer {
        if failed { return .failed }
        if loading || nextToken != nil { return .loading }
        return replies.isEmpty ? .empty : .hidden
    }

    /// Asks for the next page of replies.
    private func fetchNext() {
        guard !loading, !closed, let token = nextToken else { return }
        loading = true
        failed = false
        table.reloadData()
        let first = !firstPageLoaded
        InnerTube.shared.replies(token: token, firstPage: first) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, !self.closed else { return }
                self.loading = false
                switch result {
                case .success(let page):
                    self.firstPageLoaded = true
                    self.replies.append(contentsOf: page.comments)
                    self.nextToken = page.continuation
                case .failure:
                    self.failed = true
                }
                self.table.reloadData()
            }
        }
    }

    // MARK: Table

    /// The comment, its replies, then the footer row (when there is one).
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return 1 + replies.count + (footer == .hidden ? 0 : 1)
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.row == 0 { return CommentCell.height(for: thread, width: tableView.bounds.width, kind: .parent) }
        if indexPath.row <= replies.count {
            return CommentCell.height(for: replies[indexPath.row - 1], width: tableView.bounds.width, kind: .reply)
        }
        return 56
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: CommentCell.reuseId, for: indexPath) as! CommentCell
            cell.configure(thread, kind: .parent)
            return cell
        }
        if indexPath.row <= replies.count {
            let cell = tableView.dequeueReusableCell(withIdentifier: CommentCell.reuseId, for: indexPath) as! CommentCell
            cell.configure(replies[indexPath.row - 1], kind: .reply)
            return cell
        }
        switch footer {
        case .loading:
            let cell = tableView.dequeueReusableCell(withIdentifier: LoadingCell.reuseId, for: indexPath) as! LoadingCell
            cell.start()
            // the next page is asked for once the spinner is on screen (as the comments do)
            DispatchQueue.main.async { [weak self] in self?.fetchNext() }
            return cell
        case .failed:
            let cell = tableView.dequeueReusableCell(withIdentifier: MessageCell.reuseId, for: indexPath) as! MessageCell
            cell.configure(L10n.t("comments.loadFailed"))
            return cell
        case .empty, .hidden:
            let cell = tableView.dequeueReusableCell(withIdentifier: MessageCell.reuseId, for: indexPath) as! MessageCell
            cell.configure(footer == .empty ? L10n.t("comments.noReplies") : "")
            return cell
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if footer == .failed && indexPath.row > replies.count { fetchNext() }
    }
}

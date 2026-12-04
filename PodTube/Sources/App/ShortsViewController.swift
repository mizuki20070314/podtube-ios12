import UIKit
import AVFoundation

private final class ShortPlayerSurface: UIView {
    override class var layerClass: AnyClass { return AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { return layer as! AVPlayerLayer }
}

/// One item of the player's right-hand column: a dark round disc with a white icon, and its count or caption under it.
/// The whole item is the button, so a tap on the caption counts too.
private final class ShortActionView: UIControl {
    static let discSize: CGFloat = 48
    static let itemWidth: CGFloat = 64
    static let itemHeight: CGFloat = 68
    /// The look of a liked or disliked Short: a pale blue-white.
    private static let activeTint = UIColor(red: 0.65, green: 0.85, blue: 1, alpha: 1)

    private let disc = UIView()
    private let icon = UIImageView()
    private let caption = UILabel()

    /// Every item shows its icon from the start; the like and dislike items change theirs later with setIcon.
    init(title: String, iconName: String) {
        super.init(frame: .zero)
        disc.backgroundColor = UIColor(white: 0, alpha: 0.4)
        disc.layer.cornerRadius = ShortActionView.discSize / 2
        disc.isUserInteractionEnabled = false
        icon.contentMode = .center
        icon.tintColor = .white
        icon.isUserInteractionEnabled = false
        caption.font = Theme.font(12, .medium)
        caption.textColor = .white
        caption.textAlignment = .center
        caption.shadowColor = UIColor(white: 0, alpha: 0.6)
        caption.shadowOffset = CGSize(width: 0, height: 1)
        caption.isUserInteractionEnabled = false
        addSubviews([disc, icon, caption])
        isAccessibilityElement = true
        accessibilityLabel = title
        setIcon(iconName, active: false)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setIcon(_ name: String, active: Bool) {
        icon.image = Icons.image(name, size: 28)
        icon.tintColor = active ? ShortActionView.activeTint : UIColor.white
    }

    func setCaption(_ text: String) { caption.text = text }

    override func layoutSubviews() {
        super.layoutSubviews()
        let d = ShortActionView.discSize
        disc.frame = CGRect(x: (bounds.width - d) / 2, y: 0, width: d, height: d)
        icon.frame = disc.frame
        caption.frame = CGRect(x: 0, y: d + 4, width: bounds.width, height: 16)
    }
}

/// The compact 「登録」 pill over the video: white with black text; 「登録済み」 on a translucent dark background.
private final class ShortSubscribeButton: UIButton {
    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel?.font = Theme.font(13, .semibold)
        layer.cornerRadius = 14
        contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        setSubscribed(false)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setSubscribed(_ s: Bool) {
        if s {
            setTitle(L10n.t("video.subscribed"), for: .normal)
            setTitleColor(UIColor.white, for: .normal)
            backgroundColor = UIColor(white: 0, alpha: 0.4)
        } else {
            setTitle(L10n.t("video.subscribeShort"), for: .normal)
            setTitleColor(UIColor.black, for: .normal)
            backgroundColor = UIColor.white
        }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let t = (title(for: .normal) ?? "") as NSString
        let w = t.size(withAttributes: [.font: Theme.font(13, .semibold)]).width
        return CGSize(width: ceil(w) + 24, height: 28)
    }
}

final class ShortCell: UICollectionViewCell {
    static let reuseId = "ShortCell"

    private let surface = ShortPlayerSurface()
    private let poster = UIImageView()
    private let topShade = CAGradientLayer()
    private let bottomShade = CAGradientLayer()
    private let avatar = UIImageView()
    private let channelLabel = UILabel()
    private let subscribeButton = ShortSubscribeButton()
    private let titleLabel = UILabel()
    private let likeAction = ShortActionView(title: L10n.t("video.like"), iconName: "thumb_up_outline")
    private let dislikeAction = ShortActionView(title: L10n.t("video.dislike"), iconName: "thumb_down_outline")
    private let commentAction = ShortActionView(title: L10n.t("video.comments"), iconName: "comment_outline")
    private let shareAction = ShortActionView(title: L10n.t("video.share"), iconName: "share_outline")
    /// The channel's picture as a rounded square at the foot of the column (the "sound" button of the YouTube app).
    private let soundButton = UIControl()
    private let soundImage = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .whiteLarge)
    private let progressTrack = UIView()
    private let progress = UIView()
    private let pauseIcon = UIImageView(image: Icons.image("play_arrow", size: 64))
    private var progressFraction: CGFloat = 0
    private var disliked = false

    private(set) var video: VideoItem?
    var onTap: (() -> Void)?
    var onChannel: (() -> Void)?
    var onComments: (() -> Void)?
    var onShare: (() -> Void)?
    var onLike: (() -> Void)?
    var onDislike: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        poster.contentMode = .scaleAspectFill
        poster.clipsToBounds = true
        surface.playerLayer.videoGravity = .resizeAspectFill
        topShade.colors = [UIColor(white: 0, alpha: 0.35).cgColor, UIColor.clear.cgColor]
        bottomShade.colors = [UIColor.clear.cgColor, UIColor(white: 0, alpha: 0.6).cgColor]
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.layer.cornerRadius = 16
        avatar.isUserInteractionEnabled = true
        avatar.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(channelTapped)))
        channelLabel.font = Theme.font(14, .semibold)
        channelLabel.textColor = .white
        channelLabel.lineBreakMode = .byTruncatingTail
        channelLabel.isUserInteractionEnabled = true
        channelLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(channelTapped)))
        titleLabel.font = Theme.font(14)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        for l in [channelLabel, titleLabel] {
            l.shadowColor = UIColor(white: 0, alpha: 0.6)
            l.shadowOffset = CGSize(width: 0, height: 1)
        }
        soundButton.backgroundColor = UIColor(white: 0, alpha: 0.4)
        soundButton.layer.cornerRadius = 8
        soundButton.layer.borderWidth = 2
        soundButton.layer.borderColor = UIColor.white.cgColor
        soundButton.isAccessibilityElement = true
        soundButton.accessibilityLabel = L10n.t("video.channel")
        soundButton.addTarget(self, action: #selector(channelTapped), for: .touchUpInside)
        soundImage.contentMode = .scaleAspectFill
        soundImage.clipsToBounds = true
        soundImage.layer.cornerRadius = 6
        soundImage.isUserInteractionEnabled = false
        soundButton.addSubview(soundImage)
        spinner.color = .white
        spinner.hidesWhenStopped = true
        progressTrack.backgroundColor = UIColor(white: 1, alpha: 0.3)
        progress.backgroundColor = Theme.red
        pauseIcon.tintColor = UIColor(white: 1, alpha: 0.9)
        pauseIcon.contentMode = .center
        pauseIcon.isHidden = true

        contentView.addSubview(poster)
        contentView.addSubview(surface)
        contentView.layer.addSublayer(topShade)
        contentView.layer.addSublayer(bottomShade)
        contentView.addSubviews([pauseIcon, avatar, channelLabel, subscribeButton, titleLabel, likeAction, dislikeAction,
                                 commentAction, shareAction, soundButton, spinner, progressTrack, progress])
        likeAction.addTarget(self, action: #selector(likeTapped), for: .touchUpInside)
        dislikeAction.addTarget(self, action: #selector(dislikeTapped), for: .touchUpInside)
        commentAction.addTarget(self, action: #selector(commentsTapped), for: .touchUpInside)
        shareAction.addTarget(self, action: #selector(shareTapped), for: .touchUpInside)
        subscribeButton.addTarget(self, action: #selector(subscribeTapped), for: .touchUpInside)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        contentView.addGestureRecognizer(tap)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapped() { onTap?() }
    @objc private func channelTapped() { onChannel?() }
    @objc private func commentsTapped() { onComments?() }
    @objc private func shareTapped() { onShare?() }

    @objc private func likeTapped() {
        disliked = false
        onLike?()
        refreshLike()
        refreshDislike()
    }

    @objc private func dislikeTapped() {
        disliked = !disliked
        refreshLike()
        refreshDislike()
        onDislike?(disliked)
    }

    @objc private func subscribeTapped() {
        guard let v = video, !v.channelId.isEmpty else { return }
        var c = ChannelItem(id: v.channelId)
        c.name = v.channelName
        c.avatar = v.channelAvatar
        Account.shared.toggleSubscribe(c)
        subscribeButton.setSubscribed(Store.shared.isSubscribed(v.channelId))
    }

    /// Filled and tinted while the Short is liked (and not disliked).
    private func refreshLike() {
        guard let v = video else { return }
        let on = !disliked && Store.shared.isLiked(v.id)
        likeAction.setIcon(on ? "thumb_up" : "thumb_up_outline", active: on)
    }

    private func refreshDislike() {
        dislikeAction.setIcon(disliked ? "thumb_down" : "thumb_down_outline", active: disliked)
    }

    func configure(video v: VideoItem, entry: ShortEntry?) {
        video = v
        poster.setRemote(v.thumbnail.isEmpty ? v.thumbnailURL?.absoluteString : v.thumbnail, maxPixel: 800, fade: false)
        let e = entry?.video
        let name = (e?.channelName.isEmpty == false ? e?.channelName : v.channelName) ?? ""
        channelLabel.text = name
        titleLabel.text = (e?.title.isEmpty == false ? e?.title : v.title) ?? ""
        let av = (e?.channelAvatar.isEmpty == false ? e?.channelAvatar : v.channelAvatar) ?? ""
        avatar.setRemote(av, maxPixel: 96, fade: false)
        soundImage.setRemote(av, maxPixel: 96, fade: false)
        avatar.isHidden = av.isEmpty
        soundButton.isHidden = av.isEmpty
        likeAction.setCaption(entry?.likes ?? "")
        commentAction.setCaption(entry?.comments ?? "")
        dislikeAction.setCaption(L10n.t("video.dislike"))
        shareAction.setCaption(L10n.t("video.share"))
        let cid = (e?.channelId.isEmpty == false ? e?.channelId : v.channelId) ?? ""
        subscribeButton.isHidden = cid.isEmpty
        subscribeButton.setSubscribed(Store.shared.isSubscribed(cid))
        refreshLike()
        refreshDislike()
        setNeedsLayout()
    }

    func attach(player: AVPlayer?) { surface.playerLayer.player = player }

    func setLoading(_ on: Bool) {
        if on { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    func setPaused(_ paused: Bool) { pauseIcon.isHidden = !paused }

    func setProgress(_ f: CGFloat) {
        progressFraction = min(1, max(0, f))
        placeProgress()
    }

    /// The viewer's 低評価 for this Short (kept by the controller, so that a reused cell shows the right state).
    func setDisliked(_ on: Bool) {
        disliked = on
        refreshLike()
        refreshDislike()
    }

    /// A Short that is not 9:16 keeps its whole picture on black; the others fill the screen.
    func setFitsVideo(_ fit: Bool) {
        surface.playerLayer.videoGravity = fit ? .resizeAspect : .resizeAspectFill
        poster.contentMode = fit ? .scaleAspectFit : .scaleAspectFill
    }

    func hidePoster(_ hide: Bool) { poster.isHidden = hide }

    private func placeProgress() {
        progress.frame = CGRect(x: 0, y: contentView.bounds.height - 2, width: contentView.bounds.width * progressFraction, height: 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        poster.frame = b
        surface.frame = b
        topShade.frame = CGRect(x: 0, y: 0, width: b.width, height: min(120, b.height))
        bottomShade.frame = CGRect(x: 0, y: max(0, b.height - 260), width: b.width, height: min(260, b.height))
        pauseIcon.frame = CGRect(x: b.midX - 40, y: b.midY - 40, width: 80, height: 80)
        spinner.center = CGPoint(x: b.midX, y: b.midY)
        progressTrack.frame = CGRect(x: 0, y: b.height - 2, width: b.width, height: 2)
        placeProgress()

        // the right-hand column is stacked up from the bottom: the channel picture, then share, comments, dislike, like
        let bottom = b.height - 18
        let cx = b.width - 40
        soundButton.frame = CGRect(x: cx - 20, y: bottom - 40, width: 40, height: 40)
        soundImage.frame = soundButton.bounds.insetBy(dx: 2, dy: 2)
        var y = soundButton.frame.minY - 16 - ShortActionView.itemHeight
        for item in [shareAction, commentAction, dislikeAction, likeAction] {
            item.frame = CGRect(x: cx - ShortActionView.itemWidth / 2, y: y, width: ShortActionView.itemWidth, height: ShortActionView.itemHeight)
            y -= ShortActionView.itemHeight + 14
        }

        // bottom-left: the channel row, then the title (two lines at most); the column keeps the right-hand side
        let textW = max(40, b.width - 96)
        let titleH = TextMetrics.height(titleLabel.text ?? "", font: Theme.font(14), width: textW, maxLines: 2)
        titleLabel.frame = CGRect(x: 12, y: bottom - titleH, width: textW, height: titleH)
        let rowY = titleLabel.frame.minY - 10 - 32
        avatar.frame = CGRect(x: 12, y: rowY, width: 32, height: 32)
        let sbw: CGFloat = subscribeButton.isHidden ? 0 : subscribeButton.sizeThatFits(.zero).width
        let nameWidth: CGFloat = ((channelLabel.text ?? "") as NSString).size(withAttributes: [.font: Theme.font(14, .semibold)]).width
        let maxName: CGFloat = max(40, textW - 32 - 8 - 10 - sbw)
        let nw: CGFloat = min(nameWidth + 2, maxName)
        channelLabel.frame = CGRect(x: 52, y: rowY, width: nw, height: 32)
        subscribeButton.frame = CGRect(x: 52 + nw + 10, y: rowY + 2, width: sbw, height: 28)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        poster.image = nil
        avatar.image = nil
        soundImage.image = nil
        poster.isHidden = false
        attach(player: nil)
        pauseIcon.isHidden = true
        setLoading(false)
        disliked = false
        progressFraction = 0
    }
}

extension ShortCell: UIGestureRecognizerDelegate {
    /// Taps on the controls, the avatar and the channel name do their own job; any other tap pauses or plays the video.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let v = view, v !== contentView {
            if v is UIControl || v === avatar || v === channelLabel { return false }
            view = v.superview
        }
        return true
    }
}

final class ShortsViewController: UIViewController, HidesNavigationBar, ScrollsToTop,
                                  UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private let layout = UICollectionViewFlowLayout()
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let backButton = IconButton(icon: "arrow_back", size: 24)
    private let searchButton = IconButton(icon: "search", size: 24)
    private let moreButton = IconButton(icon: "more_vert", size: 24)
    private let stateView = StateView()

    private var videos: [VideoItem] = []
    private var entries: [String: ShortEntry] = [:]
    private var infos: [String: PlaybackInfo] = [:]
    private var requested = Set<String>()
    private let player = AVPlayer()
    private var current = -1
    private var loadingSequence = false
    private var seedStarted = false
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?
    private var generation = 0
    private var pausedByUser = false
    /// The Shorts that the viewer marked 低評価 in this session (the like state itself is in Store).
    private var dislikedIds = Set<String>()
    /// The Shorts that are not 9:16: they keep the whole picture on black.
    private var letterboxed = Set<String>()
    /// The index to scroll to once the collection has a size (a Short pushed from another screen gets its size when it appears).
    private var pendingStart: Int?

    /// A Short opened from another screen (the home shelf, a channel) rather than from the Shorts tab: the screen has a back arrow.
    var showsBackButton = false {
        didSet { backButton.isHidden = !showsBackButton }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { return .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collection.backgroundColor = .black
        collection.isPagingEnabled = true
        collection.showsVerticalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(ShortCell.self, forCellWithReuseIdentifier: ShortCell.reuseId)
        if #available(iOS 11.0, *) { collection.contentInsetAdjustmentBehavior = .never }
        view.addSubview(collection)
        // the player stays dark whatever the theme: its top bar is white over the video
        for b in [backButton, searchButton, moreButton] {
            b.tintColor = .white
            b.useThemeTint = false
        }
        backButton.isHidden = !showsBackButton
        backButton.accessibilityLabel = L10n.t("common.back")
        searchButton.accessibilityLabel = L10n.t("common.search")
        moreButton.accessibilityLabel = L10n.t("common.options")
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        searchButton.addTarget(self, action: #selector(searchTapped), for: .touchUpInside)
        moreButton.addTarget(self, action: #selector(moreTapped), for: .touchUpInside)
        view.addSubviews([backButton, searchButton, moreButton, stateView])
        stateView.onVideo = true
        stateView.isHidden = true
        stateView.onAction = { [weak self] in
            self?.seedStarted = false
            self?.seedFromHome()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(appBackgrounded),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self] _ in
            self?.tickProgress()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let t = timeObserver { player.removeTimeObserver(t) }
        detachObservers()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        var top: CGFloat = 0
        if #available(iOS 11.0, *) { top = view.safeAreaInsets.top }
        collection.frame = view.bounds
        let size = view.bounds.size
        if layout.itemSize != size {
            layout.itemSize = size
            layout.invalidateLayout()
        }
        scrollToPendingStart()
        backButton.frame = CGRect(x: 4, y: top + 4, width: 44, height: 44)
        searchButton.frame = CGRect(x: view.bounds.width - 96, y: top + 4, width: 44, height: 44)
        moreButton.frame = CGRect(x: view.bounds.width - 52, y: top + 4, width: 44, height: 44)
        stateView.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        PlayerManager.shared.pause()
        if videos.isEmpty { seedFromHome() } else if !pausedByUser { playShort() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        player.pause()
    }

    func scrollToTop() {
        if !videos.isEmpty {
            collection.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: true)
        }
    }

    @objc private func searchTapped() { Router.shared.root?.openSearchScreen() }

    @objc private func moreTapped() {
        guard current >= 0, current < videos.count else { return }
        Router.shared.showVideoMenu(videos[current])
    }

    @objc private func backTapped() { navigationController?.popViewController(animated: true) }

    @objc private func appBackgrounded() { player.pause() }

    private func playShort() {
        PlayerManager.shared.activateSession()
        player.play()
    }

    // MARK: Data

    /// Any video id works as a seed for YouTube's Shorts sequence, so the first home-feed video is used.
    private func seedFromHome() {
        if seedStarted { return }
        seedStarted = true
        stateView.showLoading()
        InnerTube.shared.home { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let page):
                    let shorts = page.videos.filter { $0.isShort }
                    if !shorts.isEmpty {
                        self.setVideos(shorts, start: 0)
                    }
                    let seed = shorts.last?.id ?? page.videos.first?.id
                    if let s = seed {
                        self.fetchSequence(seed: s, replaceIfEmpty: shorts.isEmpty)
                    } else if shorts.isEmpty {
                        self.showError("")
                    }
                case .failure(let e):
                    self.showError(e.localizedDescription)
                }
            }
        }
    }

    private func showError(_ text: String) {
        seedStarted = false
        stateView.show(icon: "cloud_off", title: L10n.t("common.error"), detail: text, button: L10n.t("common.retry"))
    }

    private func fetchSequence(seed: String, replaceIfEmpty: Bool) {
        if loadingSequence { return }
        loadingSequence = true
        InnerTube.shared.reelSequence(seed: seed) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loadingSequence = false
                switch result {
                case .success(let ids):
                    let known = Set(self.videos.map { $0.id })
                    let fresh = ids.filter { !known.contains($0) }.map { id -> VideoItem in
                        var v = VideoItem(id: id)
                        v.isShort = true
                        return v
                    }
                    if self.videos.isEmpty {
                        self.setVideos(fresh, start: 0)
                    } else if !fresh.isEmpty {
                        let start = self.videos.count
                        self.videos.append(contentsOf: fresh)
                        self.collection.insertItems(at: (start..<self.videos.count).map { IndexPath(item: $0, section: 0) })
                    }
                    if self.videos.isEmpty { self.showError("") }
                case .failure(let e):
                    if self.videos.isEmpty { self.showError(e.localizedDescription) }
                }
            }
        }
    }

    func open(videos list: [VideoItem], startIndex: Int) {
        loadViewIfNeeded()
        seedStarted = true
        setVideos(list, start: startIndex)
        if let last = list.last { fetchSequence(seed: last.id, replaceIfEmpty: false) }
    }

    private func setVideos(_ list: [VideoItem], start: Int) {
        generation += 1
        videos = list
        entries = [:]
        current = -1
        collection.reloadData()
        stateView.isHidden = list.isEmpty ? stateView.isHidden : true
        if list.isEmpty { return }
        collection.layoutIfNeeded()
        let idx = max(0, min(start, list.count - 1))
        pendingStart = idx
        scrollToPendingStart()
        DispatchQueue.main.async { self.activate(idx) }
    }

    /// Scrolls to the start index once the collection has a size: a Short pushed from another screen is laid out when it appears.
    private func scrollToPendingStart() {
        guard let idx = pendingStart, collection.bounds.height > 0, idx < videos.count else { return }
        pendingStart = nil
        collection.scrollToItem(at: IndexPath(item: idx, section: 0), at: .top, animated: false)
    }

    // MARK: Playback

    private func activate(_ index: Int) {
        guard index >= 0, index < videos.count, index != current else { return }
        current = index
        let v = videos[index]
        pausedByUser = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        detachObservers()
        if let cell = collection.cellForItem(at: IndexPath(item: index, section: 0)) as? ShortCell {
            cell.attach(player: nil)
            cell.setLoading(true)
            cell.hidePoster(false)
            cell.setPaused(false)
        }
        let gen = generation
        let vid = v.id
        loadDetails(for: v)
        loadInfo(for: vid) { [weak self] info in
            guard let self = self, gen == self.generation, self.current == index, let info = info else { return }
            PlayerManager.makeItem(for: info) { item in
                guard let item = item, self.current == index, gen == self.generation else { return }
                self.endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    self?.player.seek(to: .zero)
                    self?.playShort()
                }
                self.player.replaceCurrentItem(with: item)
                if let cell = self.collection.cellForItem(at: IndexPath(item: index, section: 0)) as? ShortCell {
                    cell.attach(player: self.player)
                    cell.setLoading(false)
                }
                self.playShort()
                self.waitForFirstFrame(index: index, gen: gen)
            }
        }
        // warm the next one
        if index + 1 < videos.count { loadInfo(for: videos[index + 1].id) { _ in } }
        if index >= videos.count - 3, let last = videos.last { fetchSequence(seed: last.id, replaceIfEmpty: false) }
    }

    private func waitForFirstFrame(index: Int, gen: Int) {
        func check(_ tries: Int) {
            guard gen == generation, current == index else { return }
            updateFit(index: index)
            if player.currentItem?.status == .readyToPlay && player.rate > 0 && player.currentTime().seconds > 0.05 {
                (collection.cellForItem(at: IndexPath(item: index, section: 0)) as? ShortCell)?.hidePoster(true)
                return
            }
            if tries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { check(tries - 1) }
            } else {
                (collection.cellForItem(at: IndexPath(item: index, section: 0)) as? ShortCell)?.hidePoster(true)
            }
        }
        check(40)
    }

    /// A picture taller than 1.6 times its width (9:16 is 1.78) is not filled to the screen: it keeps the black bars.
    private func updateFit(index: Int) {
        guard index >= 0, index < videos.count, let item = player.currentItem, item.status == .readyToPlay else { return }
        let s = item.presentationSize
        guard s.width > 0, s.height > 0 else { return }
        let id = videos[index].id
        let fit = s.height / s.width < 1.6
        if fit { letterboxed.insert(id) } else { letterboxed.remove(id) }
        (collection.cellForItem(at: IndexPath(item: index, section: 0)) as? ShortCell)?.setFitsVideo(fit)
    }

    private func detachObservers() {
        if let o = endObserver {
            NotificationCenter.default.removeObserver(o)
            endObserver = nil
        }
    }

    private func loadInfo(for id: String, completion: @escaping (PlaybackInfo?) -> Void) {
        if let i = infos[id], Date().timeIntervalSince(i.fetchedAt) < 3600 {
            completion(i)
            return
        }
        InnerTube.shared.playback(videoId: id) { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let info) = result {
                    self?.infos[id] = info
                    completion(info)
                } else {
                    completion(nil)
                }
            }
        }
    }

    private func loadDetails(for v: VideoItem) {
        if entries[v.id] != nil || requested.contains(v.id) { return }
        requested.insert(v.id)
        InnerTube.shared.reelItem(videoId: v.id) { [weak self] result in
            guard case .success(let entry) = result else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.entries[v.id] = entry
                if let i = self.videos.firstIndex(where: { $0.id == v.id }) {
                    var merged = self.videos[i]
                    if !entry.video.title.isEmpty { merged.title = entry.video.title }
                    if !entry.video.channelName.isEmpty { merged.channelName = entry.video.channelName }
                    if !entry.video.channelId.isEmpty { merged.channelId = entry.video.channelId }
                    if !entry.video.channelAvatar.isEmpty { merged.channelAvatar = entry.video.channelAvatar }
                    self.videos[i] = merged
                    if let cell = self.collection.cellForItem(at: IndexPath(item: i, section: 0)) as? ShortCell {
                        cell.configure(video: merged, entry: entry)
                    }
                }
            }
        }
    }

    private func tickProgress() {
        guard current >= 0, let cell = collection.cellForItem(at: IndexPath(item: current, section: 0)) as? ShortCell else { return }
        let d = player.currentItem?.duration.seconds ?? 0
        let t = player.currentTime().seconds
        if d.isFinite && d > 0 && t.isFinite { cell.setProgress(CGFloat(t / d)) }
    }

    // MARK: Paging

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        let h = max(1, scrollView.bounds.height)
        activate(Int((scrollView.contentOffset.y / h).rounded()))
    }

    // MARK: Collection

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { return videos.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ShortCell.reuseId, for: indexPath) as! ShortCell
        let v = videos[indexPath.item]
        cell.configure(video: v, entry: entries[v.id])
        cell.setDisliked(dislikedIds.contains(v.id))
        cell.setFitsVideo(letterboxed.contains(v.id))
        // the callbacks are weak to self: a Short pushed from another screen must be freed when the viewer goes back
        cell.onTap = { [weak self, weak cell] in
            guard let self = self, let cell = cell else { return }
            if self.player.rate > 0 {
                self.player.pause()
                self.pausedByUser = true
                cell.setPaused(true)
            } else {
                self.playShort()
                self.pausedByUser = false
                cell.setPaused(false)
            }
        }
        cell.onChannel = { [weak self] in
            Router.shared.openChannel(id: self?.entries[v.id]?.video.channelId ?? v.channelId, name: v.channelName)
        }
        cell.onComments = { Router.shared.play(v) }
        cell.onShare = {
            if let url = URL(string: "https://youtube.com/shorts/\(v.id)") { Router.shared.share(items: [v.title, url]) }
        }
        // like and dislike exclude each other: liking a disliked Short takes the dislike away
        cell.onLike = { [weak self] in
            self?.dislikedIds.remove(v.id)
            Account.shared.toggleLike(v)
        }
        cell.onDislike = { [weak self] on in
            if on { self?.dislikedIds.insert(v.id) } else { self?.dislikedIds.remove(v.id) }
            Account.shared.setLike(v, on ? .dislike : .none)
        }
        if indexPath.item == current, player.currentItem != nil {
            cell.attach(player: player)
            cell.hidePoster(player.currentTime().seconds > 0.05)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if let c = cell as? ShortCell, indexPath.item != current { c.attach(player: nil) }
    }
}

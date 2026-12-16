import AppKit
import Combine
import Foundation

struct LyricLine: Equatable {
    let time: Double
    let text: String
}

struct NowPlaying: Equatable {
    var player: String          // bundle identifier
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var position: Double
    var positionDate: Date
    var playing: Bool
    var trackID: String

    var currentPosition: Double {
        guard playing else { return position }
        return min(duration > 0 ? duration : .greatestFiniteMagnitude, position + Date().timeIntervalSince(positionDate))
    }

    var playerName: String { player == MediaMonitor.spotify ? "Spotify" : "音乐" }
}

/// Reads now-playing information from Spotify and Apple Music through their public
/// distributed notifications and AppleScript dictionaries. Lyrics come from LRCLIB.
@MainActor
final class MediaMonitor: ObservableObject {
    nonisolated static let spotify = "com.spotify.client"
    nonisolated static let music = "com.apple.Music"

    @Published private(set) var now: NowPlaying?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var lyricsState = "暂无歌词"
    @Published private(set) var tick = Date()
    @Published private(set) var soundVolume = 50
    @Published private(set) var isSeeking = false

    var onTrackChange: ((NowPlaying) -> Void)?

    private let scriptQueue = DispatchQueue(label: "meowisland.applescript")
    private var artworkKey = ""
    private var lyricsKey = ""
    private var timer: Timer?
    private var positionRevision = 0
    private var seekHoldUntil = Date.distantPast
    private var volumeLevel = 50.0
    private var volumeRevision = 0
    private var pendingVolume: (player: String, value: Int)?
    private var volumeWork: DispatchWorkItem?
    private var volumeInFlight = false
    private var lastVolumeCommand = Date.distantPast

    init() {
        if UIReview.isEnabled {
            now = NowPlaying(player: Self.music, title: "月光正好", artist: "公主的深夜歌单", album: "深夜陪伴", duration: 214, position: 72, positionDate: Date(), playing: UIReview.variant != "music-paused" && UIReview.variant != "wing-idle", trackID: "ui-preview")
            if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") { artwork = NSImage(contentsOf: icon) }
            // Original, memory-only fixture; never queries players or lyric services.
            lyrics = [LyricLine(time: 0, text: "把今天的忙碌，轻轻放下。"),
                      LyricLine(time: 24, text: "窗外的灯，慢慢睡了。"),
                      LyricLine(time: 48, text: "留一盏温柔，给晚归的你。"),
                      LyricLine(time: 64, text: "不用赶路，也不用回答。"),
                      LyricLine(time: 72, text: "月光里，有一只小猫陪着你。"),
                      LyricLine(time: 96, text: "把心事，交给安静的夜。"),
                      LyricLine(time: 120, text: "明天的风，会带来好消息。"),
                      LyricLine(time: 152, text: "现在只要，慢慢呼吸。"),
                      LyricLine(time: 182, text: "晚安，愿你梦里也有光。")]
            lyricsState = ""
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.now?.playing == true, !self.isSeeking else { return }
                    self.tick = Date()
                }
            }
            return
        }
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(spotifyChanged(_:)), name: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
        center.addObserver(self, selector: #selector(musicChanged(_:)), name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.now?.playing == true, !self.isSeeking else { return }
                self.tick = Date()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { self?.queryRunningPlayers() }
        }
    }

    var isPlaying: Bool { now?.playing == true }

    var currentLyric: String? {
        guard let now, !lyrics.isEmpty else { return nil }
        let position = now.currentPosition + 0.3
        var line: LyricLine?
        for item in lyrics {
            if item.time <= position { line = item } else { break }
        }
        return line?.text.isEmpty == false ? line?.text : nil
    }

    var progress: Double {
        guard let now, now.duration > 0 else { return 0 }
        return min(1, max(0, now.currentPosition / now.duration))
    }

    // MARK: Notifications

    @objc private func spotifyChanged(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let state = info["Player State"] as? String ?? "Stopped"
        if state == "Stopped" {
            if now?.player == Self.spotify { clear() }
            return
        }
        let track = NowPlaying(
            player: Self.spotify,
            title: info["Name"] as? String ?? "",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            duration: ((info["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000,
            position: (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0,
            positionDate: Date(),
            playing: state == "Playing",
            trackID: info["Track ID"] as? String ?? ""
        )
        adopt(track)
    }

    @objc private func musicChanged(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let state = info["Player State"] as? String ?? "Stopped"
        if state == "Stopped" {
            if now?.player == Self.music { clear() }
            return
        }
        var track = NowPlaying(
            player: Self.music,
            title: info["Name"] as? String ?? "",
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            duration: ((info["Total Time"] as? NSNumber)?.doubleValue ?? 0) / 1000,
            position: 0,
            positionDate: Date(),
            playing: state == "Playing",
            trackID: (info["PersistentID"] as? NSNumber)?.stringValue ?? (info["Name"] as? String ?? "")
        )
        if let old = now, old.trackID == track.trackID { track.position = old.currentPosition }
        adopt(track)
        syncPosition()
    }

    private func adopt(_ track: NowPlaying) {
        guard !track.title.isEmpty else { return }
        let changedPlayer = now?.player != track.player
        let changed = changedPlayer || now?.trackID != track.trackID
        // A paused player must not take over a player that is still playing.
        if let current = now, current.player != track.player, current.playing, !track.playing { return }
        var adopted = track
        if !changed, let old = now, isSeeking || Date() < seekHoldUntil {
            adopted.position = old.currentPosition
            adopted.positionDate = Date()
        }
        if changed {
            cancelSeeking()
            seekHoldUntil = .distantPast
        }
        now = adopted
        tick = Date()
        if changedPlayer { readVolume(for: track.player) }
        if changed {
            onTrackChange?(track)
            loadArtwork(for: track)
            loadLyrics(for: track)
        }
    }

    private func clear() {
        now = nil
        artwork = nil
        lyrics = []
        cancelSeeking()
        volumeWork?.cancel()
        volumeWork = nil
        pendingVolume = nil
        artworkKey = ""
        lyricsKey = ""
    }

    // MARK: Controls

    func togglePlay() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }

    /// The page owns the transient drag value. Suspend incoming position sync until release.
    func beginSeeking() {
        guard now != nil else { return }
        isSeeking = true
        positionRevision += 1
    }

    func cancelSeeking() {
        isSeeking = false
        positionRevision += 1
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, var track = now, track.duration > 0 else { cancelSeeking(); return }
        let target = min(track.duration, max(0, seconds))
        isSeeking = false
        positionRevision += 1
        let revision = positionRevision
        seekHoldUntil = Date().addingTimeInterval(0.8)
        track.position = target
        track.positionDate = Date()
        now = track
        tick = Date()
        guard !UIReview.isEnabled,
              !NSRunningApplication.runningApplications(withBundleIdentifier: track.player).isEmpty else { return }
        let name = track.player == Self.spotify ? "Spotify" : "Music"
        runScript("tell application \"\(name)\" to set player position to \(target)") { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.positionRevision == revision else { return }
                    self.syncPosition()
                }
            }
        }
    }

    /// Preserve fractional trackpad deltas; send at most one latest-value command per 160 ms.
    func adjustVolume(by delta: Double) {
        guard delta.isFinite, let player = now?.player else { return }
        volumeRevision += 1
        volumeLevel = min(100, max(0, volumeLevel + delta))
        soundVolume = Int(volumeLevel.rounded())
        guard !UIReview.isEnabled else { return }
        pendingVolume = (player, soundVolume)
        scheduleVolume()
    }

    private func scheduleVolume() {
        guard pendingVolume != nil, volumeWork == nil, !volumeInFlight else { return }
        let delay = max(0, 0.16 - Date().timeIntervalSince(lastVolumeCommand))
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flushVolume() }
        }
        volumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func flushVolume() {
        volumeWork = nil
        guard let pending = pendingVolume else { return }
        pendingVolume = nil
        guard !UIReview.isEnabled, now?.player == pending.player,
              !NSRunningApplication.runningApplications(withBundleIdentifier: pending.player).isEmpty else { return }
        lastVolumeCommand = Date()
        let name = pending.player == Self.spotify ? "Spotify" : "Music"
        volumeInFlight = true
        runScript("tell application \"\(name)\" to set sound volume to \(pending.value)") { [weak self] _ in
            guard let self else { return }
            self.volumeInFlight = false
            self.scheduleVolume()
        }
    }

    private func readVolume(for player: String) {
        guard !UIReview.isEnabled,
              !NSRunningApplication.runningApplications(withBundleIdentifier: player).isEmpty else { return }
        let revision = volumeRevision
        let name = player == Self.spotify ? "Spotify" : "Music"
        runScript("tell application \"\(name)\" to return sound volume as string") { [weak self] output in
            guard let self, self.now?.player == player, self.volumeRevision == revision,
                  let output, let value = Double(output.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return }
            self.volumeLevel = min(100, max(0, value))
            self.soundVolume = Int(self.volumeLevel.rounded())
        }
    }

    func openPlayer() {
        guard !UIReview.isEnabled, let player = now?.player, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func command(_ verb: String) {
        if UIReview.isEnabled {
            if verb == "playpause", var track = now {
                track.position = track.currentPosition
                track.positionDate = Date()
                track.playing.toggle()
                now = track
            }
            return
        }
        guard let player = now?.player ?? runningPlayer() else { return }
        let name = player == Self.spotify ? "Spotify" : "Music"
        runScript("tell application \"\(name)\" to \(verb)") { _ in }
        if verb == "playpause", var track = now {
            track.position = track.currentPosition
            track.positionDate = Date()
            track.playing.toggle()
            now = track
        }
        if verb != "playpause" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                MainActor.assumeIsolated { self?.syncPosition() }
            }
        }
    }

    private func runningPlayer() -> String? {
        for id in [Self.spotify, Self.music] where !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            return id
        }
        return nil
    }

    /// Reads state from a player that is already running when MeowIsland launches.
    /// Never launches a player that is closed.
    private func queryRunningPlayers() {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: Self.spotify).isEmpty {
            let script = """
            tell application "Spotify"
                set s to player state as string
                if s is "stopped" then return "stopped"
                set t to current track
                return s & "\n" & (name of t) & "\n" & (artist of t) & "\n" & (album of t) & "\n" & (duration of t) & "\n" & (player position) & "\n" & (id of t)
            end tell
            """
            runScript(script) { [weak self] output in
                guard let self, let output else { return }
                let parts = output.components(separatedBy: "\n")
                guard parts.count >= 7 else { return }
                self.adopt(NowPlaying(player: Self.spotify, title: parts[1], artist: parts[2], album: parts[3],
                                      duration: (Double(parts[4]) ?? 0) / 1000, position: Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0,
                                      positionDate: Date(), playing: parts[0] == "playing", trackID: parts[6]))
            }
        }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: Self.music).isEmpty {
            let script = """
            tell application "Music"
                set s to player state as string
                if s is "stopped" then return "stopped"
                set t to current track
                return s & "\n" & (name of t) & "\n" & (artist of t) & "\n" & (album of t) & "\n" & (duration of t) & "\n" & (player position) & "\n" & (persistent ID of t)
            end tell
            """
            runScript(script) { [weak self] output in
                guard let self, let output else { return }
                let parts = output.components(separatedBy: "\n")
                guard parts.count >= 7 else { return }
                self.adopt(NowPlaying(player: Self.music, title: parts[1], artist: parts[2], album: parts[3],
                                      duration: Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0, position: Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0,
                                      positionDate: Date(), playing: parts[0] == "playing", trackID: parts[6]))
            }
        }
    }

    private func syncPosition() {
        guard !UIReview.isEnabled, !isSeeking, Date() >= seekHoldUntil,
              let track = now, !NSRunningApplication.runningApplications(withBundleIdentifier: track.player).isEmpty else { return }
        let revision = positionRevision
        let name = track.player == Self.spotify ? "Spotify" : "Music"
        runScript("tell application \"\(name)\" to return (player position as string)") { [weak self] output in
            guard let self, !self.isSeeking, self.positionRevision == revision, Date() >= self.seekHoldUntil,
                  let output, let value = Double(output.replacingOccurrences(of: ",", with: ".")), value.isFinite,
                  var current = self.now, current.trackID == track.trackID, current.player == track.player else { return }
            current.position = value
            current.positionDate = Date()
            self.now = current
        }
    }

    private func runScript(_ source: String, completion: @escaping @MainActor (String?) -> Void) {
        guard !UIReview.isEnabled else { completion(nil); return }
        scriptQueue.async {
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
            let output = error == nil ? result?.stringValue : nil
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(output) } }
        }
    }

    // MARK: Artwork and lyrics

    private func loadArtwork(for track: NowPlaying) {
        let key = track.trackID
        artworkKey = key
        artwork = nil
        if track.player == Self.spotify {
            runScript("tell application \"Spotify\" to return artwork url of current track") { [weak self] output in
                guard let self, self.artworkKey == key else { return }
                if let output, let url = URL(string: output) {
                    self.downloadArtwork(url, key: key)
                } else {
                    self.searchArtwork(track, key: key)
                }
            }
        } else {
            searchArtwork(track, key: key)
        }
    }

    private func searchArtwork(_ track: NowPlaying, key: String) {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(track.artist) \(track.title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: components.url!),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (json["results"] as? [[String: Any]])?.first,
                  let small = first["artworkUrl100"] as? String,
                  let url = URL(string: small.replacingOccurrences(of: "100x100", with: "300x300")) else { return }
            self?.downloadArtwork(url, key: key)
        }
    }

    private func downloadArtwork(_ url: URL, key: String) {
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data) else { return }
            guard let self, self.artworkKey == key else { return }
            self.artwork = image
        }
    }

    private func loadLyrics(for track: NowPlaying) {
        let key = track.trackID
        lyricsKey = key
        lyrics = []
        lyricsState = "正在找歌词…"
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            URLQueryItem(name: "artist_name", value: track.artist),
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "album_name", value: track.album),
            URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))),
        ]
        Task { [weak self] in
            var lines = await Self.fetchLyrics(components.url!)
            if lines.isEmpty {
                var search = URLComponents(string: "https://lrclib.net/api/search")!
                search.queryItems = [URLQueryItem(name: "track_name", value: track.title), URLQueryItem(name: "artist_name", value: track.artist)]
                lines = await Self.fetchLyrics(search.url!)
            }
            guard let self, self.lyricsKey == key else { return }
            self.lyrics = lines
            self.lyricsState = lines.isEmpty ? "这首歌暂时没有同步歌词" : ""
        }
    }

    nonisolated private static func fetchLyrics(_ url: URL) async -> [LyricLine] {
        var request = URLRequest(url: url)
        request.setValue("MeowIsland/0.2 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let record: [String: Any]?
        if let list = json as? [[String: Any]] {
            record = list.first { ($0["syncedLyrics"] as? String)?.isEmpty == false }
        } else {
            record = json as? [String: Any]
        }
        guard let synced = record?["syncedLyrics"] as? String else { return [] }
        return parseLRC(synced)
    }

    nonisolated static func parseLRC(_ text: String) -> [LyricLine] {
        var result: [LyricLine] = []
        let pattern = try! NSRegularExpression(pattern: "\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]")
        for raw in text.components(separatedBy: .newlines) {
            let range = NSRange(raw.startIndex..., in: raw)
            let matches = pattern.matches(in: raw, range: range)
            guard !matches.isEmpty, let last = matches.last, let tail = Range(last.range, in: raw) else { continue }
            let lyric = String(raw[tail.upperBound...]).trimmingCharacters(in: .whitespaces)
            for match in matches {
                guard let m = Range(match.range(at: 1), in: raw), let s = Range(match.range(at: 2), in: raw) else { continue }
                let time = (Double(raw[m]) ?? 0) * 60 + (Double(raw[s]) ?? 0)
                result.append(LyricLine(time: time, text: lyric))
            }
        }
        return result.sorted { $0.time < $1.time }
    }
}

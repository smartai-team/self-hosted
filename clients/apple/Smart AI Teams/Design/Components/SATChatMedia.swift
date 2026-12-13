import AVKit
import SwiftUI
import UIKit

enum SATChatMedia {
    static func resolveFetchPath(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        s = s.replacingOccurrences(of: ".team-runtime", with: ".openclaw", options: .caseInsensitive)
        s = s.replacingOccurrences(of: "/team-runtime/", with: "/openclaw/", options: .caseInsensitive)
        s = s.replacingOccurrences(of: "team-runtime/", with: "openclaw/", options: .caseInsensitive)
        s = s.replacingOccurrences(of: "team-runtime-config.json", with: "openclaw.json", options: .caseInsensitive)
        s = s.replacingOccurrences(of: "~/.team-runtime", with: "~/.openclaw", options: .caseInsensitive)
        return s
    }

    static func mediaURL(tenantBase: URL, displayPath: String) -> URL? {
        let fetchPath = resolveFetchPath(displayPath)
        guard !fetchPath.isEmpty else { return nil }
        var components = URLComponents(
            url: tenantBase.appendingPathComponent("api/openclaw/media"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "path", value: "MEDIA:\(fetchPath)")]
        return components?.url
    }

    static func displayName(for path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "/")
        return parts.last.map(String.init) ?? trimmed
    }

    static func isImage(_ path: String) -> Bool {
        let s = path.lowercased()
        return [".png", ".jpg", ".jpeg", ".webp", ".gif"].contains { s.hasSuffix($0) }
    }

    static func isVideo(_ path: String) -> Bool {
        let s = path.lowercased()
        return [".mp4", ".mov", ".m4v", ".mkv", ".avi", ".wmv", ".flv", ".webm"].contains { s.hasSuffix($0) }
    }

    static func isAudio(_ path: String) -> Bool {
        let s = path.lowercased()
        return [".mp3", ".wav", ".ogg", ".m4a"].contains { s.hasSuffix($0) }
    }

    static func authHeaders(accessToken: String?) -> [String: String] {
        var headers = ["X-SAT-Client": AppConfig.clientHeader]
        if let accessToken, !accessToken.isEmpty {
            headers["Authorization"] = "Bearer \(accessToken)"
        }
        return headers
    }

    /// Extract `MEDIA:` / `media:` workspace paths (line-based and inline).
    static func extractMediaArtifacts(from text: String) -> (cleanText: String, media: [String]) {
        var media: [String] = []
        var seen = Set<String>()

        func normalizePath(_ raw: String) -> String {
            var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while let last = path.last, ",.;:!?)\"'".contains(last) {
                path.removeLast()
            }
            if !path.hasPrefix("/"), path.hasPrefix("workspace/") || path.hasPrefix("tmp/") {
                path = "/\(path)"
            }
            return path
        }

        func addPath(_ raw: String) {
            let path = normalizePath(raw)
            guard !path.isEmpty else { return }
            if seen.insert(path).inserted {
                media.append(path)
            }
        }

        var keptLines: [String] = []
        for line in text.components(separatedBy: "\n") {
            if let match = line.range(of: #"(?i)^\s*MEDIA:(.+)\s*$"#, options: .regularExpression) {
                let captured = String(line[match]).replacingOccurrences(
                    of: #"(?i)^\s*MEDIA:"#,
                    with: "",
                    options: .regularExpression
                )
                addPath(captured)
                continue
            }
            keptLines.append(line)
        }

        var result = keptLines.joined(separator: "\n")
        let inlinePattern = #"(?i)\b(?:MEDIA:|media:)(/\S+)"#
        guard let regex = try? NSRegularExpression(pattern: inlinePattern) else {
            return (result.trimmingCharacters(in: .whitespacesAndNewlines), media)
        }

        let ns = result as NSString
        var removalRanges: [NSRange] = []
        regex.enumerateMatches(in: result, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match, match.numberOfRanges > 1 else { return }
            addPath(ns.substring(with: match.range(at: 1)))
            removalRanges.append(match.range)
        }

        for range in removalRanges.sorted(by: { $0.location > $1.location }) {
            if let swiftRange = Range(range, in: result) {
                result.removeSubrange(swiftRange)
            }
        }

        result = result
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (result, media)
    }
}

struct SATChatMediaArtifactCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme

    let path: String
    let mediaURL: URL
    let accessToken: String?
    var isUser: Bool = false

    @State private var loadError = false

    var body: some View {
        if session.isShowingCachedWorkspace {
            VStack(alignment: .leading, spacing: 4) {
                Label(SATChatMedia.displayName(for: path), systemImage: "paperclip")
                    .lineLimit(2)
                Text(session.isWorkspaceSynchronizing ? "Reconnecting to open" : "Reconnect to open")
                    .foregroundStyle(theme.palette.textMuted)
            }
            .font(.caption)
            .padding(12)
            .accessibilityElement(children: .combine)
        } else { mediaContent }
    }

    @ViewBuilder private var mediaContent: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Artifact")
                        .font(.satCaption2.weight(.bold))
                        .foregroundStyle(isUser ? Color.white.opacity(0.85) : p.textMuted)
                    Text(SATChatMedia.displayName(for: path))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(isUser ? Color.white.opacity(0.9) : p.textMuted)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            if loadError {
                Text("File not on disk yet — generation may still be running or failed.")
                    .font(.satCaption)
                    .foregroundStyle(p.danger)
            } else if SATChatMedia.isImage(path) {
                SATAuthenticatedImageView(url: mediaURL, accessToken: accessToken, onError: { loadError = true })
                    .frame(maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if SATChatMedia.isVideo(path) {
                SATAuthenticatedVideoPlayer(url: mediaURL, accessToken: accessToken, onError: { loadError = true })
                    .frame(maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if SATChatMedia.isAudio(path) {
                SATAuthenticatedAudioPlayer(url: mediaURL, accessToken: accessToken, onError: { loadError = true })
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isUser ? Color.white.opacity(0.12) : p.surface.opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(isUser ? Color.white.opacity(0.25) : p.border.opacity(0.35), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Media artifact, \(SATChatMedia.displayName(for: path))")
    }
}

private struct SATAuthenticatedImageView: View {
    let url: URL
    let accessToken: String?
    var onError: () -> Void

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            await load()
        }
    }

    @MainActor
    private func load() async {
        image = nil
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in SATChatMedia.authHeaders(accessToken: accessToken) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let uiImage = UIImage(data: data)
            else {
                onError()
                return
            }
            image = uiImage
        } catch {
            onError()
        }
    }
}

private struct SATAuthenticatedVideoPlayer: View {
    let url: URL
    let accessToken: String?
    var onError: () -> Void

    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 9, contentMode: .fit)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .background(Color.black.opacity(0.92))
        .task(id: url) {
            await preparePlayer()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    @MainActor
    private func preparePlayer() async {
        player?.pause()
        player = nil
        let headers = SATChatMedia.authHeaders(accessToken: accessToken)
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        do {
            let playable = try await asset.load(.isPlayable)
            guard playable else {
                onError()
                return
            }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        } catch {
            onError()
        }
    }
}

private struct SATAuthenticatedAudioPlayer: View {
    let url: URL
    let accessToken: String?
    var onError: () -> Void

    @State private var player: AVPlayer?
    @State private var isPlaying = false

    var body: some View {
        HStack(spacing: 12) {
            Button {
                guard let player else { return }
                if isPlaying {
                    player.pause()
                } else {
                    player.play()
                }
                isPlaying.toggle()
                SATHaptics.light()
            } label: {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 36))
            }
            .buttonStyle(.plain)
            .disabled(player == nil)

            Text("Audio clip")
                .font(.satCaption.weight(.semibold))
                .foregroundStyle(.secondary)

            if player == nil {
                Spacer(minLength: 0)
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: url) {
            await preparePlayer()
        }
        .onDisappear {
            player?.pause()
            player = nil
            isPlaying = false
        }
    }

    @MainActor
    private func preparePlayer() async {
        let headers = SATChatMedia.authHeaders(accessToken: accessToken)
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        do {
            let playable = try await asset.load(.isPlayable)
            guard playable else {
                onError()
                return
            }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        } catch {
            onError()
        }
    }
}

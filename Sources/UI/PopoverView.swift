import SwiftUI

/// The popover content. Layout follows design/popover-reference.png:
/// header, hero (mic -> pause), player row, settings, footer.
struct PopoverView: View {
    @ObservedObject var model: MicPauseModel
    @ObservedObject var login: LoginItemController

    private var status: AppStatus { model.status }
    private let gutter: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            header
            separator
            hero
            separator
            player
            separator
            settings
            separator
            footer
        }
        .frame(width: 312)
    }

    private var separator: some View {
        Divider().padding(.horizontal, gutter)
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text("MicPause")
                .font(.system(size: 22, weight: .bold))
            Spacer()
            Circle()
                .fill(healthColor)
                .frame(width: 11, height: 11)
                .help(status.headline)
                .accessibilityLabel(status.headline)
        }
        .padding(.horizontal, gutter)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var healthColor: Color {
        switch status.health {
        case .healthy: return .green
        case .disabled: return Color(nsColor: .tertiaryLabelColor)
        case .attention: return .orange
        }
    }

    // MARK: Hero: microphone -> pause

    private var hero: some View {
        HStack(spacing: 22) {
            Image(systemName: micSymbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(status.micActive ? Color.accentColor : Color.secondary)
                .frame(width: 44)
            Image(systemName: "arrow.right")
                .font(.system(size: 44, weight: .ultraLight))
                .foregroundStyle(status.ownsPause ? Color.accentColor : Color.secondary)
            circle(symbol: heroSymbol, size: 58, fill: heroFill)
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.headline)
        .help(status.headline)
    }

    private var micSymbol: String {
        switch status.health {
        case .disabled: return "mic.slash"
        default: return status.micActive ? "mic.fill" : "mic"
        }
    }

    private var heroSymbol: String {
        status.health == .attention ? "exclamationmark" : "pause.fill"
    }

    private var heroFill: Color {
        switch status.health {
        case .attention: return .orange
        case .disabled: return Color(nsColor: .tertiaryLabelColor)
        case .healthy: return status.ownsPause ? .accentColor : Color(nsColor: .tertiaryLabelColor)
        }
    }

    // MARK: Player

    private var player: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                circle(symbol: playerSymbol, size: 50, fill: playerFill)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Circle().fill(playerDot).frame(width: 8, height: 8)
                        Text(status.playerName).font(.system(size: 16, weight: .medium))
                    }
                    Text(status.playerStateText)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    if let nowPlaying = status.nowPlayingText {
                        Text(nowPlaying)
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .help([status.playerStateText, status.nowPlayingText].compactMap { $0 }.joined(separator: ": "))

            ForEach(Array(status.notices.enumerated()), id: \.offset) { _, notice in
                noticeView(notice.text, action: notice.action)
            }
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var playerSymbol: String {
        switch status.player.state {
        case .playing: return "play.fill"
        case .paused, .stopped: return "pause.fill"
        case .notRunning, .unknown: return "music.note"
        }
    }

    private var playerFill: Color {
        switch status.player.state {
        case .playing, .paused, .stopped: return .accentColor
        case .notRunning, .unknown: return Color(nsColor: .tertiaryLabelColor)
        }
    }

    private var playerDot: Color {
        switch status.player.state {
        case .playing, .paused, .stopped: return .accentColor
        case .notRunning: return Color(nsColor: .tertiaryLabelColor)
        case .unknown: return status.issue == nil ? Color(nsColor: .tertiaryLabelColor) : .orange
        }
    }

    // MARK: Settings

    private var settings: some View {
        VStack(spacing: 10) {
            toggleRow(
                "Auto pause",
                help: "Pause your music player (Kaset, Spotify or Music) when any app starts using a microphone, and resume afterwards.",
                isOn: Binding(get: { status.enabled }, set: { model.setEnabled($0) }))
            toggleRow(
                "Launch at login",
                help: "Open MicPause automatically when you log in.",
                isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
            if let message = login.message {
                noticeView(message, action: nil,
                           buttonTitle: login.needsApproval ? "Open Login Items" : nil,
                           buttonAction: { login.openSystemSettings() })
            }
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, 14)
    }

    private func toggleRow(_ title: String, help: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: 15))
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .help(help)
        .accessibilityElement(children: .combine)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 15))
                .keyboardShortcut("q")
                .help("Quit MicPause (⌘Q)")
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, 12)
    }

    // MARK: Pieces

    private func circle(symbol: String, size: CGFloat, fill: Color) -> some View {
        ZStack {
            Circle().fill(fill)
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func noticeView(
        _ text: String,
        action: NoticeAction?,
        buttonTitle: String? = nil,
        buttonAction: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if action == .openAutomationSettings {
                Button("Open Automation Settings") { MicPauseModel.openAutomationSettings() }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
            } else if let buttonTitle, let buttonAction {
                Button(buttonTitle, action: buttonAction)
                    .buttonStyle(.link)
                    .font(.system(size: 12))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

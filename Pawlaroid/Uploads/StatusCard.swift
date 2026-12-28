import SatelliteNebula
import SwiftUI

/// Observed by the card alone, because the grid lays out again whenever the whole page changes.
@MainActor @Observable
final class ShownStatus {
    var status: BackupStatus?
}

struct StatusCard: View {
    let shown: ShownStatus
    let backup: Backup?
    let start: () -> Void

    var body: some View {
        if let status = shown.status, !status.counts.isEmpty {
            let isRunning = backup?.isRunning == true
            StatusCardContent(status: status, state: status.state(after: backup?.problem, isRunning: isRunning), isRunning: isRunning, start: start)
        }
    }
}

/// It's apart from the card, which can be scrolled off the screen.
struct StatusAnnouncer: View {
    let shown: ShownStatus
    let backup: Backup?

    var body: some View {
        Color.clear.onChange(of: shown.status?.state(after: backup?.problem, isRunning: backup?.isRunning == true)) { old, state in
            if old != nil, let state { AccessibilityNotification.Announcement(state.title).post() }
        }
    }
}

private struct StatusCardContent: View {
    let status: BackupStatus
    let state: BackupStatus.State
    let isRunning: Bool
    let start: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(state.symbol, tint: state.tint)
                ViewThatFits(in: .horizontal) {
                    HStack { heading; Spacer(minLength: 8); detail }
                    VStack(alignment: .leading) { heading; detail }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if state == .backingUp {
                ProgressView(value: status.progress).progressViewStyle(.statusCard)
                key
            }
            if let message = status.message(for: state) {
                Text(message).font(.subheadline).foregroundStyle(Color.textSecondary)
            }
            if state == .outOfSpace {
                Button("Try again", action: start).buttonStyle(.grayCapsule)
            } else if state == .waiting || state == .backingUp && !isRunning && status[.queued] > 0 {
                Button("Back up now", action: start).buttonStyle(.grayCapsule)
            }
        }
        .padding(.init(top: 12, leading: 16, bottom: 16, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surfacePanel, in: .rect(cornerRadius: CornerRadius.card))
    }

    private var heading: some View {
        Text(state.title).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private var detail: some View {
        Group {
            if state == .backingUp {
                Text("\(status[.uploaded].formatted()) of \(status.total.formatted())").monospacedDigit()
            } else if state == .backedUp, let finishedAt = status.finishedAt {
                TimelineView(.periodic(from: finishedAt, by: 60)) { Text(BackupStatus.text(for: finishedAt, now: $0.date)) }
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.textSecondary)
    }

    private var key: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: textSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 8
        ) {
            ForEach([.uploaded, .uploading, .queued] + [.failed, .skipped].filter { status[$0] > 0 }, id: \.self) { photoStatus in
                HStack(spacing: 8) {
                    KeyBadge(status: photoStatus)
                    Text("\(status[photoStatus].formatted()) \(photoStatus.spokenName)").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.textSecondary)
    }
}

private struct KeyBadge: View {
    let status: PhotoStatus
    @ScaledMetric(relativeTo: .subheadline) private var size = 20.0

    var body: some View {
        ZStack {
            Circle().fill(status.color)
            Circle().stroke(.white.opacity(0.28)).padding(-0.5)
            if let symbol = status.symbol {
                Image(systemName: symbol).font(.system(size: size * 0.45, weight: .bold))
            } else {
                ZStack {
                    Circle().stroke(lineWidth: size * 0.1).opacity(0.34)
                    Circle().trim(to: 0.42).stroke(style: .init(lineWidth: size * 0.1, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                .padding(size * 0.27)
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .environment(\.colorScheme, .light)
        .accessibilityHidden(true)
    }
}

private struct StatusCardProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        let fraction = configuration.fractionCompleted ?? 0
        Capsule().fill(Color.controlFill)
            .overlay {
                GeometryReader { track in
                    Capsule().fill(Color.accentPrimary).frame(width: fraction == 0 ? 0 : max(track.size.width * fraction, track.size.height))
                }
            }
            .frame(height: 6)
            .animationUnlessReduceMotion(value: fraction)
            .accessibilityElement()
            .accessibilityLabel("Backed up")
            .accessibilityValue(fraction.formatted(.percent.rounded(rule: .down, increment: 1)))
    }
}

private extension ProgressViewStyle where Self == StatusCardProgressStyle {
    static var statusCard: StatusCardProgressStyle { StatusCardProgressStyle() }
}

private extension BackupStatus.State {
    var symbol: String {
        switch self {
        case .outOfSpace: "externaldrive"
        case .notReachable: "wifi.slash"
        case .waiting: "clock"
        case .backingUp: "arrow.up"
        case .backedUp: "checkmark"
        }
    }

    var tint: Color {
        switch self {
        case .outOfSpace: .stateError
        case .notReachable: .stateWarning
        case .waiting, .backingUp: .accentPrimary
        case .backedUp: .stateSuccess
        }
    }
}

#Preview {
    let states: [([PhotoStatus: Int], BackupStatus.State)] = [
        ([.uploaded: 4210, .queued: 13], .waiting), ([.uploaded: 4210, .uploading: 3, .queued: 55_787, .skipped: 214], .backingUp),
        ([.uploaded: 4210, .queued: 13], .notReachable),
        ([.uploaded: 4210, .failed: 3, .queued: 10], .outOfSpace), ([.uploaded: 60_000], .backedUp), ([.uploaded: 60_000, .failed: 3], .backedUp),
    ]
    ScrollView {
        ForEach(states.indices, id: \.self) { index in
            StatusCardContent(status: BackupStatus(counts: states[index].0, finishedAt: .now), state: states[index].1, isRunning: true) {}
        }
        .padding(16)
    }
    .background(Color.surfacePage)
}

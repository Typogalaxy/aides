import AidesCore
import SwiftUI

struct ChatTimelineScale: Equatable {
    let count: Int
    let height: CGFloat

    private var span: CGFloat { min(max(0, height - 16), CGFloat(max(0, count - 1)) * 11) }
    private var start: CGFloat { (height - span) / 2 }

    func position(of index: Int) -> CGFloat {
        guard count > 1 else { return height / 2 }
        return start + CGFloat(index) / CGFloat(count - 1) * span
    }

    func nearest(to y: CGFloat) -> Int {
        guard count > 1, span > 0 else { return 0 }
        return Int((fraction(at: y) * CGFloat(count - 1)).rounded())
    }

    func fraction(at y: CGFloat) -> CGFloat {
        guard span > 0 else { return 0 }
        return min(1, max(0, (y - start) / span))
    }

    func contains(_ y: CGFloat) -> Bool {
        (start - 8)...(start + span + 8) ~= y
    }

    var tickCount: Int {
        min(count, 1 + Int(span / 8))
    }

    func tick(for messageIndex: Int) -> Int {
        guard count > 1, tickCount > 1 else { return 0 }
        return Int((CGFloat(messageIndex) / CGFloat(count - 1) * CGFloat(tickCount - 1)).rounded())
    }

    func position(ofTick tick: Int) -> CGFloat {
        guard tickCount > 1 else { return height / 2 }
        return start + CGFloat(tick) / CGFloat(tickCount - 1) * span
    }
}

struct ChatTimelineRail: View {
    static let gutter: CGFloat = 39

    let messages: [Message]
    let visibleIDs: Set<UUID>
    let bookmarkedIDs: Set<UUID>
    let jump: (UUID, Bool) -> Void
    let scrub: (CGFloat) -> Void
    let toggleBookmark: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredID: UUID?
    @State private var overRail = false
    @State private var overPreview = false
    @State private var previewID: UUID?
    @State private var lastScrubUpdate: ContinuousClock.Instant?
    @State private var lastScrollUpdate: ContinuousClock.Instant?
    @State private var isScrubbing = false
    @State private var accessibilityID: UUID?

    private let indices: [UUID: Int]

    init(
        messages: [Message], visibleIDs: Set<UUID>, bookmarkedIDs: Set<UUID>,
        jump: @escaping (UUID, Bool) -> Void, scrub: @escaping (CGFloat) -> Void,
        toggleBookmark: @escaping (UUID) -> Void
    ) {
        self.messages = messages
        self.visibleIDs = visibleIDs
        self.bookmarkedIDs = bookmarkedIDs
        self.jump = jump
        self.scrub = scrub
        self.toggleBookmark = toggleBookmark
        indices = Dictionary(messages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = ChatTimelineScale(count: messages.count, height: geometry.size.height)
            let hovered = hoveredID.flatMap { indices[$0] }
            let visible = Set(visibleIDs.compactMap { indices[$0] })
            let active = accessibilityID.flatMap { indices[$0] } ?? visible.min()

            ZStack(alignment: .topLeading) {
                rail(scale: scale, hovered: hovered, active: active, visible: visible)
                    .frame(width: Self.gutter, height: geometry.size.height)
                if !isScrubbing, let hovered = previewID.flatMap({ indices[$0] }) {
                    let width = min(295, max(1, geometry.size.width - Self.gutter - 12))
                    let height: CGFloat = 100
                    let center = min(max(height / 2, scale.position(ofTick: scale.tick(for: hovered))), max(height / 2, geometry.size.height - height / 2))
                    preview(messages[hovered], at: hovered)
                        .frame(width: width, height: height)
                        .offset(x: Self.gutter, y: center - height / 2)
                        .onHover { overPreview = $0 }
                        .transition(.opacity)
                }
            }
        }
        .task(id: isScrubbing ? nil : hoveredID) {
            guard !isScrubbing, let hoveredID else { return }
            // Avoid laying out a new preview for every mark passed at speed.
            try? await Task.sleep(for: .milliseconds(52))
            guard !Task.isCancelled else { return }
            if previewID == nil {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.13)) { previewID = hoveredID }
            } else {
                previewID = hoveredID
            }
        }
        .onChange(of: visibleIDs) { _, ids in
            if let accessibilityID, !ids.contains(accessibilityID) { self.accessibilityID = nil }
        }
        .task(id: overRail || overPreview) {
            guard !overRail && !overPreview else { return }
            // Let the pointer cross from the rail to the bookmark button.
            try? await Task.sleep(for: .milliseconds(230))
            guard !Task.isCancelled else { return }
            hoveredID = nil
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.13)) {
                previewID = nil
            }
        }
    }

    private func rail(scale: ChatTimelineScale, hovered: Int?, active: Int?, visible: Set<Int>) -> some View {
        // Several messages can share one drawn tick, but remain individual jump targets.
        let visibleTicks = Set(visible.map { scale.tick(for: $0) })
        let bookmarkedTicks = Set(bookmarkedIDs.compactMap { indices[$0] }.map { scale.tick(for: $0) })
        let focus = hovered.map { scale.tick(for: $0) }

        return ZStack {
            ChatTimelineTicks(scale: scale, visible: visibleTicks, bookmarks: bookmarkedTicks)
                .equatable()
            if let focus {
                ChatTimelineFocus(scale: scale, focus: focus, visible: visibleTicks)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion || isScrubbing ? nil : .easeOut(duration: 0.10), value: focus != nil)
        .contentShape(.rect)
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                updateHover(at: point.y, scale: scale)
            case .ended:
                overRail = false
            }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard scale.contains(drag.startLocation.y), abs(drag.translation.height) >= 4 else { return }
                updateScrub(at: drag.location.y, scale: scale)
            }
            .onEnded { drag in
                guard scale.contains(drag.startLocation.y) else { return }
                finishInteraction(at: drag.location.y, scale: scale)
            })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Chat timeline"))
        .accessibilityValue("\((hovered ?? active ?? 0) + 1) / \(messages.count)")
        .accessibilityAdjustableAction { direction in
            let index = hovered ?? active ?? 0
            let target: Int
            switch direction {
            case .increment: target = min(index + 1, messages.count - 1)
            case .decrement: target = max(0, index - 1)
            @unknown default: return
            }
            accessibilityID = messages[target].id
            jump(messages[target].id, true)
        }
        .accessibilityActions {
            let id = messages[hovered ?? active ?? 0].id
            Button(bookmarkLabel(for: id)) { toggleBookmark(id) }
        }
        .accessibilityIdentifier("chat-timeline-rail")
    }

    private func updateHover(at y: CGFloat, scale: ChatTimelineScale) {
        overRail = scale.contains(y)
        if overRail { hoveredID = messages[scale.nearest(to: y)].id }
    }

    private func updateScrub(at y: CGFloat, scale: ChatTimelineScale) {
        let now = ContinuousClock.now
        if let lastScrubUpdate, now - lastScrubUpdate < .milliseconds(16) { return }
        if !isScrubbing {
            isScrubbing = true
            overPreview = false
            previewID = nil
        }
        lastScrubUpdate = now
        hoveredID = messages[scale.nearest(to: y)].id
        if lastScrollUpdate.map({ now - $0 >= .milliseconds(36) }) != false {
            lastScrollUpdate = now
            scrub(scale.fraction(at: y))
        }
    }

    private func finishInteraction(at y: CGFloat, scale: ChatTimelineScale) {
        defer {
            lastScrubUpdate = nil
            lastScrollUpdate = nil
            isScrubbing = false
        }
        let id = messages[scale.nearest(to: y)].id
        jump(id, !isScrubbing)
    }

    private func bookmarkLabel(for id: UUID) -> String {
        bookmarkedIDs.contains(id) ? L10n.text("Remove bookmark") : L10n.text("Bookmark message")
    }

    private func preview(_ message: Message, at index: Int) -> some View {
        let saved = bookmarkedIDs.contains(message.id)
        let name = bookmarkLabel(for: message.id)
        let title = previewTitle(for: message, at: index)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    jump(message.id, true)
                } label: {
                    Text(title)
                        .desktopUIFont(.callout, weight: .semibold)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    toggleBookmark(message.id)
                } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(saved ? Color.accentColor : Color.secondary)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)
            }
            Button {
                jump(message.id, true)
            } label: {
                Text(String(message.text.prefix(420)))
                    .desktopUIFont(.body)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(DesktopSurface.content(in: colorScheme))
                .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.quaternary)
                .allowsHitTesting(false)
        }
    }

    private func previewTitle(for message: Message, at index: Int) -> String {
        switch message.role {
        case .user: return L10n.text("Your message")
        case .system: return L10n.text("System message")
        case .assistant:
            let prompt = messages[..<index].last(where: \.isUser)?.text
            return prompt?.split(whereSeparator: \.isNewline).first.map { String($0.prefix(100)) } ?? "Aides"
        }
    }
}

private struct ChatTimelineTicks: View, Equatable {
    let scale: ChatTimelineScale
    let visible: Set<Int>
    let bookmarks: Set<Int>

    var body: some View {
        Canvas { context, _ in
            var regular = Path()
            var inView = Path()
            var saved = Path()
            for tick in 0..<scale.tickCount {
                let y = scale.position(ofTick: tick)
                let bar = CGRect(x: 10, y: y - 1, width: 7, height: 2)
                if visible.contains(tick) {
                    inView.addRect(bar)
                } else {
                    regular.addRect(bar)
                }
                if bookmarks.contains(tick) {
                    saved.addEllipse(in: CGRect(x: 35, y: y - 1.5, width: 3, height: 3))
                }
            }
            context.fill(regular, with: .color(.primary.opacity(0.25)))
            context.fill(inView, with: .color(.primary.opacity(0.58)))
            context.fill(saved, with: .color(.accentColor))
        }
    }
}

private struct ChatTimelineFocus: View {
    let scale: ChatTimelineScale
    let focus: Int
    let visible: Set<Int>

    var body: some View {
        Canvas { context, _ in
            let start = max(0, focus - 3)
            let end = min(scale.tickCount - 1, focus + 3)
            for tick in start...end {
                let distance = abs(focus - tick)
                let width: CGFloat = switch distance {
                case 0: 27
                case 1: 21
                case 2: 15
                default: 11
                }
                let thickness: CGFloat = distance == 0 ? 3 : 2
                let y = scale.position(ofTick: tick)
                // Extend neighbouring marks past their existing seven-point segment.
                let x: CGFloat = distance == 0 ? 10 : 17
                let bar = CGRect(x: x, y: y - thickness / 2, width: width - (x - 10), height: thickness)
                let opacity = distance == 0 ? 1.0 : visible.contains(tick) ? 0.58 : 0.25
                context.fill(Path(bar), with: .color(.primary.opacity(opacity)))
            }
        }
    }
}

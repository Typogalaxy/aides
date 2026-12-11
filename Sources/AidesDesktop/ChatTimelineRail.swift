import AidesCore
import SwiftUI

struct ChatTimelineScale {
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
        let fraction = min(1, max(0, (y - start) / span))
        return Int((fraction * CGFloat(count - 1)).rounded())
    }

    func contains(_ y: CGFloat) -> Bool {
        (start - 8)...(start + span + 8) ~= y
    }

    var drawingStride: Int {
        max(1, Int(ceil(CGFloat(max(0, count - 1)) / max(1, span / 4))))
    }
}

struct ChatTimelineRail: View {
    static let gutter: CGFloat = 39

    let messages: [Message]
    let visibleIDs: Set<UUID>
    let bookmarkedIDs: Set<UUID>
    let jump: (UUID, Bool) -> Void
    let toggleBookmark: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredID: UUID?
    @State private var overRail = false
    @State private var overPreview = false
    @State private var lastScrubbedID: UUID?
    @State private var accessibilityID: UUID?

    var body: some View {
        GeometryReader { geometry in
            let scale = ChatTimelineScale(count: messages.count, height: geometry.size.height)
            let hovered = messages.firstIndex { $0.id == hoveredID }
            let active = messages.firstIndex { $0.id == accessibilityID } ?? messages.firstIndex { visibleIDs.contains($0.id) }

            ZStack(alignment: .topLeading) {
                rail(scale: scale, hovered: hovered, active: active)
                    .frame(width: Self.gutter, height: geometry.size.height)
                if let hovered {
                    let width = min(295, max(1, geometry.size.width - Self.gutter - 12))
                    let height: CGFloat = 100
                    let center = min(max(height / 2, scale.position(of: hovered)), max(height / 2, geometry.size.height - height / 2))
                    preview(messages[hovered], at: hovered)
                        .frame(width: width, height: height)
                        .position(x: Self.gutter + width / 2, y: center)
                        .onHover { overPreview = $0 }
                }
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
        }
    }

    private func rail(scale: ChatTimelineScale, hovered: Int?, active: Int?) -> some View {
        Canvas { context, _ in
            for (index, message) in messages.enumerated() {
                let isHovered = hovered == index
                let isVisible = visibleIDs.contains(message.id)
                let isBookmarked = bookmarkedIDs.contains(message.id)
                if !isHovered && !isVisible && !isBookmarked && index != messages.count - 1 &&
                    index % scale.drawingStride != 0 { continue }

                let distance = hovered.map { abs($0 - index) } ?? 4
                let length = max(7, 19 - CGFloat(distance) * 4)
                let y = scale.position(of: index)
                let color: Color = if isBookmarked || isHovered { .accentColor }
                    else if isVisible { .primary.opacity(0.53) }
                    else { .secondary.opacity(0.38) }
                let bar = CGRect(x: 10, y: y - 1, width: length, height: 2)
                context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(color))
                if isBookmarked {
                    context.fill(Path(ellipseIn: CGRect(x: bar.maxX + 3, y: y - 2, width: 4, height: 4)),
                                 with: .color(color))
                }
            }
        }
        .contentShape(.rect)
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                overRail = scale.contains(point.y)
                if overRail { hoveredID = messages[scale.nearest(to: point.y)].id }
            case .ended:
                overRail = false
            }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard scale.contains(drag.startLocation.y), abs(drag.translation.height) >= 4 else { return }
                let id = messages[scale.nearest(to: drag.location.y)].id
                guard lastScrubbedID != id else { return }
                lastScrubbedID = id
                hoveredID = id
                jump(id, false)
            }
            .onEnded { drag in
                defer { lastScrubbedID = nil }
                guard scale.contains(drag.startLocation.y) else { return }
                let id = messages[scale.nearest(to: drag.location.y)].id
                if lastScrubbedID != id { jump(id, lastScrubbedID == nil) }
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
        .desktopModalCard(in: colorScheme)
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

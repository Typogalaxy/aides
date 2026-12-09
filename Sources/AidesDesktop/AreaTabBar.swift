import SwiftUI

struct AreaTabBar: View {
    let tabs: [WorkspaceTab]
    let selection: WorkspaceTab?
    let title: (WorkspaceTab) -> String
    let select: (WorkspaceTab) -> Void
    let close: (WorkspaceTab) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(tabs) { tab in
                    tabButton(tab)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .frame(height: 39)
        .accessibilityIdentifier("area-tab-bar")
    }

    private func tabButton(_ tab: WorkspaceTab) -> some View {
        let selected = selection == tab
        let name = title(tab)
        return HStack(spacing: 2) {
            Button { select(tab) } label: {
                Text(name)
                    .desktopUIFont(.callout, weight: selected ? .medium : .regular)
                    .lineLimit(1)
                    .frame(maxWidth: 180, alignment: .leading)
                    .padding(.horizontal, 8)
                    .frame(height: 25)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(name)
            if tab != .dashboard {
                Button { close(tab) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 19, height: 25)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.text("Close \(name)"))
                .padding(.trailing, 3)
            }
        }
        .background(selected ? DesktopSurface.selection : .clear, in: .rect(cornerRadius: 6))
    }
}

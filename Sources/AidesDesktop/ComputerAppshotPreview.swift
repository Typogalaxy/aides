import AppKit
import SwiftUI

struct ComputerAppshotPreview: View {
    let appshot: AppshotDraft

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ComputerReviewSheet(title: L10n.text("Review current window")) {
            ComputerDetailRow(L10n.text("App"), value: appshot.observation.appID)
            ComputerDetailRow(L10n.text("Window"), value: appshot.observation.windowTitle.isEmpty ? L10n.text("Untitled") : appshot.observation.windowTitle)
            if let data = appshot.observation.screenshot, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 250, alignment: .leading)
                    .accessibilityLabel(L10n.text("Window screenshot"))
            }
            if let notice = appshot.observation.notice {
                Text(L10n.error(notice)).desktopUIFont(.caption).foregroundStyle(.secondary)
            }
            ForEach(appshot.observation.elements) { element in
                VStack(alignment: .leading, spacing: 2) {
                    Text(element.label.isEmpty ? element.role : element.label)
                        .desktopUIFont(.caption, weight: .semibold)
                    if let value = element.value, !value.isEmpty {
                        Text(value).desktopUIFont(.caption).textSelection(.enabled)
                    }
                }
            }
        } actions: {
            Button(L10n.text("Done")) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

import AppKit
import SwiftUI

enum DesktopSurface {
    static let pageInset: CGFloat = 20

    static func content(in scheme: ColorScheme) -> Color {
        switch scheme {
        case .light: .white
        case .dark: Color(red: 0.10, green: 0.10, blue: 0.11)
        @unknown default: Color(nsColor: .windowBackgroundColor)
        }
    }

    static func modalBackdrop(in scheme: ColorScheme) -> Color {
        .gray.opacity(scheme == .dark ? 0.27 : 0.24)
    }
}

extension View {
    func desktopModalCard(in scheme: ColorScheme) -> some View {
        background(DesktopSurface.content(in: scheme), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.primary.opacity(0.10))
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.23), radius: 24, y: 9)
    }
}

struct DesktopNavigationMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

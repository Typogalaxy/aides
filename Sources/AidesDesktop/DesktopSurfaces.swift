import AppKit
import SwiftUI

enum DesktopSurface {
    static let pageInset: CGFloat = 20
    static var selection: Color { Color.accentColor.opacity(0.25) }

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

    static func accentLabel(in scheme: ColorScheme) -> Color {
        var accent: NSColor?
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        appearance?.performAsCurrentDrawingAppearance {
            accent = NSColor.controlAccentColor.usingColorSpace(.sRGB)
        }
        guard let accent else { return .white }
        func linear(_ component: CGFloat) -> CGFloat {
            component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        let luminance = linear(accent.redComponent) * 0.2126
            + linear(accent.greenComponent) * 0.7152
            + linear(accent.blueComponent) * 0.0722
        return luminance > 0.179 ? .black : .white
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

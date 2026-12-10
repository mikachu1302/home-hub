import SwiftUI
import UIKit
import HomeHubCore

/// The home-screen icon: one per palette (tools/gen_ios_icons.py). iOS shows its own alert on every change, so the
/// icon changes only when the user picks one in Settings > Look, never with the palette (AGENTS.md).
enum LauncherIcon {
    /// The alternate icon of a palette, or nil for the default (neon) one.
    static func name(_ palette: String) -> String? {
        palette == "neon" || palette.isEmpty || !PaletteData.all.contains(where: { $0.id == palette }) ? nil : "icon_" + palette
    }

    @MainActor
    static func apply(_ palette: String) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        let target = name(palette)
        guard UIApplication.shared.alternateIconName != target else { return }
        UIApplication.shared.setAlternateIconName(target) { _ in }
    }
}

/// The preview of a palette's icon (the real icon art from the asset catalogue).
struct AppIconPreview: View {
    let palette: String
    var size: CGFloat = 56

    var body: some View {
        Image("preview_" + (PaletteData.all.contains { $0.id == palette } ? palette : "neon"))
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

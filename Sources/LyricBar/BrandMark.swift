import SwiftUI

/// The app icon, drawn in code from the same shapes as the icon file: the dark plate and the
/// "L" whose foot is the line being sung, gold as far as it has been sung. Using it wherever the
/// app shows its own logo keeps every logo the same as the icon, whichever icon the Dock or
/// Finder happen to have cached.
struct BrandMark: View {
    var size: CGFloat

    var body: some View {
        let plate = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        ZStack(alignment: .topLeading) {
            plate.fill(LinearGradient(
                colors: [Color(white: 0.175), Color(white: 0.115), Color(white: 0.07)],
                startPoint: .top,
                endPoint: .bottom
            ))
            // The L sits where it does in the icon: a 380 by 500 box, 222 in and 162 down on a plate 824 wide.
            LMark(split: 0.563, thickness: 0.21)
                .frame(width: size * 380 / 824, height: size * 500 / 824)
                .offset(x: size * 222 / 824, y: size * 162 / 824)
        }
        .frame(width: size, height: size)
        .overlay(
            plate.strokeBorder(
                LinearGradient(colors: [Color.white.opacity(0.30), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                lineWidth: max(0.5, size / 70)
            )
        )
        .shadow(color: .black.opacity(0.28), radius: size * 0.09, y: size * 0.045)
        .accessibilityHidden(true)
    }
}

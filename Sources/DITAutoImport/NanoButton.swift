import SwiftUI
import AppKit

enum NanoButtonVariant {
    case primary
    case secondary
}

/// Pure Vector Glazed Ceramic Keycap Button Style (釉面陶瓷质感按钮)
/// - Secondary: High-fired warm porcelain white keycap (#FFFFFF -> #F3F2EE) with glossy white top specular rim,
///   sculpted bottom ceramic bevel, and zero bitmap/brownish texture artifacts.
/// - Primary: Glazed Braun Signal Coral-Orange ceramic keycap (#F1662D -> #CE4610) with glossy top glaze rim.
/// - Zero `.onContinuousHover` per-pixel invalidations: uses `.onHover(Bool)` for instant, zero-lag 120Hz feel.
struct NanoButtonStyle: ButtonStyle {
    let variant: NanoButtonVariant
    let isEnabled: Bool
    let fullWidth: Bool
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        let cornerRadius: CGFloat = (variant == .primary) ? 10.5 : 8.5
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let pressed = configuration.isPressed && isEnabled
        let hovered = isHovering && isEnabled && !pressed

        configuration.label
            .padding(.horizontal, variant == .primary ? 22 : 12.5)
            .padding(.vertical, variant == .primary ? 11.5 : 6.5)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                ceramicFill(pressed: pressed, hovered: hovered)
            )
            .clipShape(shape)
            // Outer ceramic glaze rim (subtle darker lower lip simulates 1.5mm porcelain thickness)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: variant == .primary
                            ? [
                                LinenTheme.hex(0xD94B14).opacity(isEnabled ? 0.85 : 0.35),
                                LinenTheme.hex(0xAD3609).opacity(isEnabled ? 0.95 : 0.35)
                            ]
                            : [
                                hovered ? LinenTheme.hex(0xD6D5CE) : LinenTheme.hex(0xE2E1DC),
                                hovered ? LinenTheme.hex(0xBFBDBA) : LinenTheme.hex(0xCCCBC4)
                            ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
            // Inner top specular glaze catchlight
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(pressed ? 0.15 : (variant == .primary ? 0.46 : 1.0)),
                            Color.white.opacity(variant == .primary ? 0.05 : 0.30),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.1
                )
                .padding(1)
            )
            // Crisp contact + ambient ceramic shadow (fixed radius when hovering, collapses on press)
            .shadow(
                color: variant == .primary
                    ? LinenTheme.clay.opacity(isEnabled ? (pressed ? 0.12 : (hovered ? 0.32 : 0.24)) : 0.0)
                    : LinenTheme.shadow.opacity(pressed ? 0.03 : (hovered ? 0.09 : 0.065)),
                radius: pressed ? 1 : (variant == .primary ? 7 : 3),
                x: 0,
                y: pressed ? 0.5 : (variant == .primary ? 3.5 : 1.5)
            )
            .offset(y: pressed ? 1.0 : 0.0)
            .scaleEffect(pressed ? 0.992 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.46)
            .animation(.easeOut(duration: 0.09), value: pressed)
            .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private func ceramicFill(pressed: Bool, hovered: Bool) -> some View {
        if variant == .primary {
            if pressed {
                LinearGradient(
                    colors: [LinenTheme.hex(0xC94410), LinenTheme.hex(0xDC511A)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else if hovered {
                LinearGradient(
                    colors: [LinenTheme.hex(0xF66F37), LinenTheme.hex(0xE65920), LinenTheme.hex(0xD34912)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: [LinenTheme.hex(0xF0652C), LinenTheme.hex(0xE2551D), LinenTheme.hex(0xCE4610)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        } else {
            if pressed {
                // Concave depressed porcelain
                LinearGradient(
                    colors: [LinenTheme.hex(0xECECE7), LinenTheme.hex(0xF6F6F3)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else if hovered {
                LinearGradient(
                    colors: [Color.white, LinenTheme.hex(0xFDFDFB), LinenTheme.hex(0xF6F5F1)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: [Color.white, LinenTheme.hex(0xFBFBF9), LinenTheme.hex(0xF2F1ED)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }
}

struct NanoButton: View {
    let title: String
    let systemImage: String?
    let variant: NanoButtonVariant
    let isEnabled: Bool
    let fullWidth: Bool
    let statusDotColor: Color?
    let action: () -> Void

    init(
        _ title: String,
        systemImage: String? = nil,
        variant: NanoButtonVariant = .secondary,
        isEnabled: Bool = true,
        fullWidth: Bool? = nil,
        statusDotColor: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.variant = variant
        self.isEnabled = isEnabled
        self.fullWidth = fullWidth ?? (variant == .primary)
        self.statusDotColor = statusDotColor
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot = statusDotColor {
                    Circle()
                        .fill(dot)
                        .frame(width: 7, height: 7)
                }
                if let icon = systemImage {
                    Image(systemName: icon)
                        .font(.system(size: variant == .primary ? 13.5 : 11.5, weight: .semibold))
                }
                Text(title)
                    .font(variant == .primary ? DITFont.semibold(14.5) : DITFont.medium(12.5))
                    .tracking(0.15)
                    .lineLimit(1)
            }
            .foregroundColor(
                variant == .primary
                    ? Color.white
                    : LinenTheme.ink
            )
        }
        .buttonStyle(NanoButtonStyle(variant: variant, isEnabled: isEnabled, fullWidth: fullWidth))
        .disabled(!isEnabled)
    }
}

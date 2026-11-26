import SwiftUI
import AppKit

enum NanoButtonVariant {
    case primary
    case secondary
}

struct NanoButtonStyle: ButtonStyle {
    let variant: NanoButtonVariant
    let isEnabled: Bool
    let fullWidth: Bool
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        let assetName = (variant == .primary) ? "btn_import_primary" : "btn_secondary_surface"
        let cornerRadius: CGFloat = (variant == .primary) ? 10 : 8
        let pressed = configuration.isPressed && isEnabled

        configuration.label
            .padding(.horizontal, variant == .primary ? 22 : 12)
            .padding(.vertical, variant == .primary ? 12 : 7)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                ZStack {
                    if let nsImg = DITAssets.image(named: assetName) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFill()
                    } else {
                        LinearGradient(
                            colors: variant == .primary
                                ? [Color(red: 0.91, green: 0.37, blue: 0.14), Color(red: 0.83, green: 0.29, blue: 0.08)]
                                : [Color(red: 0.985, green: 0.982, blue: 0.972), Color(red: 0.953, green: 0.948, blue: 0.933)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }

                    if variant == .secondary {
                        Color(red: 0.99, green: 0.985, blue: 0.975).opacity(isHovering && isEnabled ? 0.55 : 0.35)
                    } else if isHovering && isEnabled && !pressed {
                        Color.white.opacity(0.08)
                    }

                    if pressed {
                        Color.black.opacity(variant == .primary ? 0.14 : 0.06)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        variant == .primary
                            ? Color(red: 0.72, green: 0.24, blue: 0.06).opacity(isEnabled ? 0.65 : 0.25)
                            : Color(red: 0.85, green: 0.84, blue: 0.80),
                        lineWidth: 1
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(variant == .primary ? 0.34 : 0.95), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        lineWidth: 1
                    )
                    .padding(1)
            )
            .shadow(
                color: variant == .primary
                    ? Color(red: 0.85, green: 0.32, blue: 0.08).opacity(isEnabled ? (pressed ? 0.12 : 0.28) : 0.0)
                    : Color.black.opacity(pressed ? 0.03 : 0.09),
                radius: pressed ? 1 : (variant == .primary ? 6 : 3),
                x: 0,
                y: pressed ? 0.5 : (variant == .primary ? 3 : 1.5)
            )
            .offset(y: pressed ? 1.0 : 0.0)
            .scaleEffect(pressed ? 0.99 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.48)
            .animation(.easeOut(duration: 0.10), value: pressed)
            .animation(.easeOut(duration: 0.14), value: isHovering)
            .onHover { hovering in
                isHovering = hovering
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
                        .font(.system(size: variant == .primary ? 14 : 12, weight: .semibold))
                }
                Text(title)
                    .font(variant == .primary ? DITFont.semibold(15) : DITFont.medium(12.5))
                    .tracking(0.15)
            }
            .foregroundColor(
                variant == .primary
                    ? Color.white
                    : Color(red: 0.15, green: 0.15, blue: 0.14)
            )
        }
        .buttonStyle(NanoButtonStyle(variant: variant, isEnabled: isEnabled, fullWidth: fullWidth))
        .disabled(!isEnabled)
    }
}

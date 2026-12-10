import SwiftUI
import AppKit

// MARK: - Warm Porcelain White Palette (暖瓷白 / 骨瓷质感 — Clean High-Luminance Ivory, Zero Brownish Cast)

enum LinenTheme {
    static func hex(_ v: UInt32) -> Color {
        Color(
            red: Double((v >> 16) & 0xFF) / 255.0,
            green: Double((v >> 8) & 0xFF) / 255.0,
            blue: Double(v & 0xFF) / 255.0
        )
    }

    static let canvasTop = hex(0xFCFCFA) // Luminous bone-china top glaze
    static let canvas    = hex(0xF8F8F5) // Pure Warm Porcelain White base (zero muddy beige/brown)
    static let canvasBot = hex(0xF3F3EF) // Soft porcelain lower base
    static let rail      = hex(0xF2F2EE) // Clean matte porcelain left rail
    static let surface   = hex(0xFFFFFF) // Glazed white porcelain card surface
    static let surfaceLo = hex(0xFAF9F7) // Subtle lower glaze stop for 3D ceramic curvature
    static let sunken    = hex(0xF0F0EC) // Clean recessed porcelain well
    static let hair      = hex(0xE5E5E0) // 1px fine porcelain border
    static let line      = hex(0xDCDCD6) // 1px crisp silver-porcelain divider

    // Clean neutral-warm ink ladder (zero brown tint)
    static let ink       = hex(0x1C1C1E) // Primary graphite ink
    static let ink2      = hex(0x6B6B66) // Secondary neutral grey
    static let ink3      = hex(0x9A9A94) // Tertiary caption grey

    // Functional accents
    static let clay      = hex(0xE2551D) // Glazed Signal Orange — primary CTA & Disk A
    static let clayDeep  = hex(0xC94410)
    static let claySoft  = hex(0xFFF1EB)

    static let slate     = hex(0x0D9488) // Precision Teal — Disk B
    static let slateText = hex(0x0F766E)
    static let slateSoft = hex(0xE6F4F2)

    static let sage      = hex(0x1FA355) // Connected & verified green
    static let sageText  = hex(0x167E40)
    static let sageSoft  = hex(0xE8F6ED)

    static let ochre     = hex(0xD98818) // Detected Log badge
    static let ochreText = hex(0xA36208)
    static let ochreSoft = hex(0xFDF3E3)

    static let rose      = hex(0xD93829) // Error / disconnected
    static let roseText  = hex(0xB3261A)
    static let roseSoft  = hex(0xFCEAE8)

    static let mat       = hex(0xE8E8E4) // Neutral viewing mat for LUT & Live Monitor stage
    static let paperRim  = hex(0xFFFFFF) // Crisp white ceramic specular rim
    static let shadow    = hex(0x1C1C1E)
}

enum BraunTheme {
    static let windowTopBg   = LinenTheme.canvasTop
    static let windowBg      = LinenTheme.canvas
    static let windowBotBg   = LinenTheme.canvasBot
    static let sidebarBg     = LinenTheme.rail
    static let slotFill      = LinenTheme.sunken
    static let cardFill      = LinenTheme.surface
    static let dividerLine   = LinenTheme.line
    static let borderLight   = LinenTheme.hair
    static let textPrimary   = LinenTheme.ink
    static let textSecondary = LinenTheme.ink2
    static let braunOrange   = LinenTheme.clay
    static let statusGreen   = LinenTheme.sage
    static let alertRed      = LinenTheme.rose
}

extension DITFont {
    public static func num(_ size: CGFloat, weight: DITFontWeight = .semibold) -> Font {
        switch weight {
        case .regular:  return regular(size).monospacedDigit()
        case .medium:   return medium(size).monospacedDigit()
        case .semibold: return semibold(size).monospacedDigit()
        case .bold:     return bold(size).monospacedDigit()
        }
    }
}

// MARK: - Zero-Overhead Static Warm Porcelain Window Background

struct AmbientLinenBackground: View {
    var isSnapshotPreview: Bool = false
    var cursorPosition: CGPoint? = nil

    var body: some View {
        LinearGradient(
            colors: [LinenTheme.canvasTop, LinenTheme.canvasBot],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Demand-Driven 120Hz Hover Spring Driver (Zero Idle Cost, Sub-Pixel Filtered)

final class LinenHoverDriver: ObservableObject {
    @Published private(set) var point: CGPoint? = nil
    @Published private(set) var presence: Double = 0
    @Published private(set) var isHovering: Bool = false

    var response: Double = 0.22
    var damping: Double = 0.80
    var releaseResponse: Double = 0.44
    var releaseDamping: Double = 0.70

    private var targetPoint: CGPoint? = nil
    private var pointValue: CGPoint = .zero
    private var pointVelocity: CGPoint = .zero
    private var presenceValue: Double = 0
    private var presenceVelocity: Double = 0

    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0

    deinit {
        timer?.invalidate()
    }

    func setHover(_ unit: CGPoint?) {
        if let unit {
            // Ignore sub-pixel hand tremor when spring is already settled so timer stays stopped
            if let prev = targetPoint,
               timer == nil,
               abs(prev.x - unit.x) < 0.008,
               abs(prev.y - unit.y) < 0.008 {
                return
            }
            targetPoint = unit
            if !isHovering { isHovering = true }
            if presenceValue < 0.001, presence < 0.001 {
                pointValue = unit
                pointVelocity = .zero
            }
        } else {
            guard targetPoint != nil || isHovering || timer != nil else { return }
            targetPoint = nil
            if isHovering { isHovering = false }
        }
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let raw = now - lastTick
        lastTick = now
        guard raw > 0 else { return }
        let dt = min(raw, 1.0 / 30.0)
        let steps = max(1, Int((dt / (1.0 / 240.0)).rounded(.up)))
        let h = dt / Double(steps)

        let releasing = (targetPoint == nil)
        let resp = releasing ? releaseResponse : response
        let zeta = releasing ? releaseDamping : damping
        let omega = 2.0 * Double.pi / resp
        let goal = targetPoint ?? CGPoint(x: 0.5, y: 0.5)
        let presenceGoal = releasing ? 0.0 : 1.0

        for _ in 0..<steps {
            let ax = -2.0 * zeta * omega * Double(pointVelocity.x) - omega * omega * (Double(pointValue.x) - Double(goal.x))
            let ay = -2.0 * zeta * omega * Double(pointVelocity.y) - omega * omega * (Double(pointValue.y) - Double(goal.y))
            pointVelocity.x += CGFloat(ax * h)
            pointVelocity.y += CGFloat(ay * h)
            pointValue.x += pointVelocity.x * CGFloat(h)
            pointValue.y += pointVelocity.y * CGFloat(h)

            let ap = -2.0 * zeta * omega * presenceVelocity - omega * omega * (presenceValue - presenceGoal)
            presenceVelocity += ap * h
            presenceValue += presenceVelocity * h
        }
        presenceValue = max(0, min(1, presenceValue))

        let pointSettled = abs(Double(pointValue.x - goal.x)) < 0.0008
            && abs(Double(pointValue.y - goal.y)) < 0.0008
            && abs(Double(pointVelocity.x)) < 0.005
            && abs(Double(pointVelocity.y)) < 0.005
        let presenceSettled = abs(presenceValue - presenceGoal) < 0.003
            && abs(presenceVelocity) < 0.02

        if pointSettled { pointValue = goal; pointVelocity = .zero }
        if presenceSettled { presenceValue = presenceGoal; presenceVelocity = 0 }

        let newPoint: CGPoint? = (releasing && presenceValue <= 0) ? nil : pointValue
        if point != newPoint { point = newPoint }
        if abs(presence - presenceValue) > 0.0005 || presenceSettled {
            presence = presenceValue
        }

        if pointSettled && presenceSettled {
            stop()
        }
    }
}

// MARK: - Pure Vector Glazed Porcelain Card + Optional See-Saw Tilt (Zero NSVisualEffectView Lag!)

struct SeesawGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 14
    var tint: Color = LinenTheme.surface
    var tintOpacity: Double = 1.0
    var borderColor: Color? = nil
    var borderWidth: CGFloat = 1.0
    var enableTilt: Bool = true
    var maxTilt: Double? = nil
    var isQuietAtRest: Bool = false
    var isSnapshotPreview: Bool = false

    @Environment(\.braunDropdownManager) private var dropdownManager
    @StateObject private var driver = LinenHoverDriver()
    @State private var cardSize: CGSize = .zero

    static func tiltParameters(hover: UnitPoint?, size: CGSize, overrideMax: Double?) -> (angle: Double, axisX: CGFloat, axisY: CGFloat, dx: Double, dy: Double) {
        guard let h = hover else { return (0, 0, 1, 0, 0) }
        let dx = Double(max(-1, min(1, (h.x - 0.5) * 2.0)))
        let dy = Double(max(-1, min(1, (h.y - 0.5) * 2.0)))
        let magnitude = min(1.0, (dx * dx + dy * dy).squareRoot())
        guard magnitude > 0.005 else { return (0, 0, 1, 0, 0) }
        let maxDim = max(Double(max(size.width, size.height)), 160.0)
        let limit = overrideMax ?? min(6.5, max(2.4, 2000.0 / maxDim))
        return (limit * magnitude, CGFloat(-dy), CGFloat(dx), dx, dy)
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let interactive = (enableTilt || isQuietAtRest) && !isSnapshotPreview

        if isQuietAtRest && isSnapshotPreview {
            content
        } else if !interactive {
            // Fast static glazed porcelain path — zero hover tracking, zero GeometryReader, zero 3D matrix
            content
                .background(
                    LinearGradient(
                        colors: [Color.white, LinenTheme.surfaceLo],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(borderColor ?? LinenTheme.hair, lineWidth: borderWidth)
                        .allowsHitTesting(false)
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.95), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        lineWidth: 1
                    )
                    .padding(1)
                    .allowsHitTesting(false)
                )
                .shadow(color: LinenTheme.shadow.opacity(0.05), radius: 6, x: 0, y: 2.5)
        } else {
            interactiveBody(content: content, shape: shape)
        }
    }

    private func interactiveBody(content: Content, shape: RoundedRectangle) -> some View {
        let dropdownOpen = (dropdownManager?.activeID != nil)
        let isLive = !(isSnapshotPreview || dropdownOpen)
        let presence = isLive ? driver.presence : 0
        let hovering = isLive && driver.isHovering
        let rawHover = (isLive && driver.point != nil) ? driver.point : nil
        let hoverUnit = rawHover.map { UnitPoint(x: max(0, min(1, $0.x)), y: max(0, min(1, $0.y))) }

        let tilt = Self.tiltParameters(
            hover: (enableTilt && isLive) ? hoverUnit : nil,
            size: cardSize,
            overrideMax: maxTilt
        )
        let spotRadius = max(max(cardSize.width, cardSize.height) * 0.58, 140)
        let showSurface = !isQuietAtRest || hovering

        return content
            .background(
                Group {
                    if showSurface {
                        LinearGradient(
                            colors: [Color.white, LinenTheme.surfaceLo],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
            )
            .overlay(
                ZStack {
                    if let h = hoverUnit, presence > 0.002 {
                        RadialGradient(
                            colors: [
                                Color.white.opacity(0.72),
                                LinenTheme.hex(0xFFF9F6).opacity(0.22),
                                Color.clear
                            ],
                            center: h,
                            startRadius: 2,
                            endRadius: spotRadius
                        )
                        .opacity(presence)

                        shape.strokeBorder(
                            RadialGradient(
                                colors: [
                                    Color.white,
                                    LinenTheme.clay.opacity(0.38),
                                    Color.clear
                                ],
                                center: h,
                                startRadius: 0,
                                endRadius: 190
                            ),
                            lineWidth: 1.3
                        )
                        .opacity(presence)
                    }
                }
                .allowsHitTesting(false)
            )
            .clipShape(shape)
            .overlay(
                Group {
                    if showSurface {
                        shape.strokeBorder(
                            borderColor ?? LinenTheme.hair,
                            lineWidth: borderWidth
                        )
                        .overlay(
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.92), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                ),
                                lineWidth: 1
                            )
                            .padding(1)
                        )
                    }
                }
                .allowsHitTesting(false)
            )
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { cardSize = geo.size }
                        .onChange(of: geo.size) { cardSize = $0 }
                }
            )
            .rotation3DEffect(
                .degrees(tilt.angle * presence),
                axis: (x: tilt.axisX, y: tilt.axisY, z: 0),
                anchor: .center,
                anchorZ: 0,
                perspective: 0.50
            )
            .shadow(
                color: LinenTheme.shadow.opacity(!showSurface ? 0.0 : (0.048 + 0.042 * presence)),
                radius: 7,
                x: CGFloat(-tilt.dx * 3.2 * presence),
                y: CGFloat(2.5 - tilt.dy * 2.2 * presence)
            )
            .onContinuousHover { phase in
                guard !isSnapshotPreview else { return }
                switch phase {
                case .active(let pt):
                    guard cardSize.width > 1, cardSize.height > 1 else { return }
                    driver.setHover(CGPoint(
                        x: max(0, min(1, pt.x / cardSize.width)),
                        y: max(0, min(1, pt.y / cardSize.height))
                    ))
                case .ended:
                    driver.setHover(nil)
                }
            }
    }
}

struct RecessedSlotModifier: ViewModifier {
    var cornerRadius: CGFloat = 10
    var isSelected: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(LinenTheme.sunken))
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            isSelected ? LinenTheme.clay.opacity(0.72) : LinenTheme.hex(0xD8D7D0),
                            Color.white.opacity(0.96)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isSelected ? 1.5 : 1.0
                )
            )
    }
}

struct CeramicCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 12
    var enableTilt: Bool = true

    func body(content: Content) -> some View {
        content.modifier(
            SeesawGlassCardModifier(
                cornerRadius: cornerRadius,
                enableTilt: enableTilt
            )
        )
    }
}

extension View {
    func recessedSlot(cornerRadius: CGFloat = 10, isSelected: Bool = false) -> some View {
        modifier(RecessedSlotModifier(cornerRadius: cornerRadius, isSelected: isSelected))
    }

    func ceramicCard(cornerRadius: CGFloat = 12, enableTilt: Bool = true) -> some View {
        modifier(CeramicCardModifier(cornerRadius: cornerRadius, enableTilt: enableTilt))
    }

    func linenGlassCard(
        cornerRadius: CGFloat = 14,
        tint: Color = LinenTheme.surface,
        tintOpacity: Double = 1.0,
        borderColor: Color? = nil,
        borderWidth: CGFloat = 1.0,
        enableTilt: Bool = true,
        maxTilt: Double? = nil,
        isQuietAtRest: Bool = false,
        isSnapshotPreview: Bool = false
    ) -> some View {
        modifier(
            SeesawGlassCardModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                tintOpacity: tintOpacity,
                borderColor: borderColor,
                borderWidth: borderWidth,
                enableTilt: enableTilt,
                maxTilt: maxTilt,
                isQuietAtRest: isQuietAtRest,
                isSnapshotPreview: isSnapshotPreview
            )
        )
    }
}

// MARK: - Shared Warm Porcelain Section Headers, Chips & Switches

struct LinenSectionHeader<Trailing: View>: View {
    let zh: String
    let en: String
    @ViewBuilder var trailing: Trailing

    init(_ zh: String, en: String, @ViewBuilder trailing: () -> Trailing) {
        self.zh = zh
        self.en = en
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(zh)
                .font(DITFont.semibold(14))
                .foregroundColor(LinenTheme.ink)
            Text(en.uppercased())
                .font(DITFont.medium(10))
                .tracking(1.2)
                .foregroundColor(LinenTheme.ink3)
            Spacer(minLength: 6)
            trailing
        }
    }
}

extension LinenSectionHeader where Trailing == EmptyView {
    init(_ zh: String, en: String) {
        self.init(zh, en: en) { EmptyView() }
    }
}

struct LinenChip: View {
    let text: String
    var fg: Color = LinenTheme.ink2
    var bg: Color = LinenTheme.sunken
    var dot: Color? = nil
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let d = dot {
                Circle().fill(d).frame(width: 6, height: 6)
            }
            if let icon = systemImage {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(DITFont.medium(11))
                .lineLimit(1)
        }
        .foregroundColor(fg)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(bg)
        .clipShape(Capsule())
    }
}

struct LinenSwitch: View {
    let isOn: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: {
            if !isDisabled {
                withAnimation(.easeOut(duration: 0.16)) {
                    action()
                }
            }
        }) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? LinenTheme.sage : LinenTheme.line)
                    .frame(width: 34, height: 20)
                Circle()
                    .fill(Color.white)
                    .frame(width: 16, height: 16)
                    .padding(2)
                    .shadow(color: LinenTheme.shadow.opacity(0.16), radius: 1.5, y: 1)
            }
            .opacity(isDisabled ? 0.5 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

// MARK: - Zero-Lag In-Window Glazed Porcelain Dropdown Overlay Host

struct BraunDropdownOverlayOption: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let badge: String?
    let isSelected: Bool
    let action: () -> Void
}

struct BraunDropdownOverlaySection: Identifiable {
    let id: String
    let title: String?
    let options: [BraunDropdownOverlayOption]
}

struct BraunDropdownFooterAction {
    let title: String
    let systemImage: String
    let action: () -> Void
}

@MainActor
final class BraunDropdownManager: ObservableObject {
    @Published var activeID: String?
    @Published var anchorRect: CGRect = .zero
    @Published var menuWidth: CGFloat = 290
    @Published var sections: [BraunDropdownOverlaySection] = []
    @Published var footerAction: BraunDropdownFooterAction?

    func toggle(
        id: String,
        anchorRect: CGRect,
        width: CGFloat,
        sections: [BraunDropdownOverlaySection],
        footerAction: BraunDropdownFooterAction?
    ) {
        if activeID == id {
            dismiss()
            return
        }
        self.anchorRect = anchorRect
        self.menuWidth = width
        self.sections = sections
        self.footerAction = footerAction
        withAnimation(.easeOut(duration: 0.13)) {
            self.activeID = id
        }
    }

    func dismiss() {
        guard activeID != nil else { return }
        withAnimation(.easeOut(duration: 0.10)) {
            self.activeID = nil
        }
    }
}

private struct BraunDropdownManagerKey: EnvironmentKey {
    static let defaultValue: BraunDropdownManager? = nil
}

extension EnvironmentValues {
    var braunDropdownManager: BraunDropdownManager? {
        get { self[BraunDropdownManagerKey.self] }
        set { self[BraunDropdownManagerKey.self] = newValue }
    }
}

struct BraunDropdownHostModifier: ViewModifier {
    @ObservedObject var manager: BraunDropdownManager

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: "BraunDropdownRoot")
            .environment(\.braunDropdownManager, manager)
            .overlay(alignment: .topLeading) {
                if manager.activeID != nil {
                    GeometryReader { containerGeo in
                        ZStack(alignment: .topLeading) {
                            Color.black.opacity(0.001)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    manager.dismiss()
                                }

                            floatingPanel(containerSize: containerGeo.size)
                        }
                        .frame(width: containerGeo.size.width, height: containerGeo.size.height, alignment: .topLeading)
                    }
                    .zIndex(999)
                }
            }
    }

    @ViewBuilder
    private func floatingPanel(containerSize: CGSize) -> some View {
        let totalRows = manager.sections.reduce(0) { $0 + $1.options.count }
        let sectionHeaders = manager.sections.filter { $0.title?.isEmpty == false }.count
        let estHeight = min(320.0, CGFloat(totalRows) * 32.0 + CGFloat(sectionHeaders) * 20.0 + (manager.footerAction != nil ? 40.0 : 16.0))
        let panelW = min(manager.menuWidth, max(200, containerSize.width - 16))
        let spaceBelow = containerSize.height - manager.anchorRect.maxY - 10
        let openAbove = spaceBelow < estHeight && manager.anchorRect.minY > estHeight + 16
        let posX = max(8, min(containerSize.width - panelW - 8, manager.anchorRect.minX))
        let posY = openAbove
            ? max(8, manager.anchorRect.minY - estHeight - 6)
            : min(containerSize.height - estHeight - 8, manager.anchorRect.maxY + 6)

        let listBody = VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(manager.sections.enumerated()), id: \.element.id) { secIdx, section in
                if let secTitle = section.title, !secTitle.isEmpty {
                    Text(secTitle)
                        .font(DITFont.semibold(10))
                        .foregroundColor(LinenTheme.ink3)
                        .padding(.horizontal, 9)
                        .padding(.top, secIdx == 0 ? 2 : 5)
                }

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(section.options) { opt in
                        BraunOverlayOptionRow(option: opt) {
                            opt.action()
                            manager.dismiss()
                        }
                    }
                }

                if secIdx < manager.sections.count - 1 {
                    Rectangle()
                        .fill(LinenTheme.hair)
                        .frame(height: 1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
            }
        }
        .padding(7)

        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(spacing: 0) {
            if totalRows > 8 || manager.sections.count > 2 {
                ScrollView {
                    listBody
                }
                .frame(height: estHeight - (manager.footerAction != nil ? 38 : 0))
            } else {
                listBody
            }

            if let footer = manager.footerAction {
                Rectangle()
                    .fill(LinenTheme.hair)
                    .frame(height: 1)

                Button(action: {
                    manager.dismiss()
                    footer.action()
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: footer.systemImage)
                            .font(.system(size: 11, weight: .semibold))
                        Text(footer.title)
                            .font(DITFont.semibold(11.5))
                        Spacer()
                    }
                    .foregroundColor(LinenTheme.clay)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: panelW)
        .background(Color.white)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinenTheme.line, lineWidth: 1))
        .shadow(color: LinenTheme.shadow.opacity(0.14), radius: 14, x: 0, y: 6)
        .compositingGroup()
        .offset(x: posX, y: posY)
        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: openAbove ? .bottomLeading : .topLeading)))
    }
}

extension View {
    func braunDropdownHost(manager: BraunDropdownManager) -> some View {
        modifier(BraunDropdownHostModifier(manager: manager))
    }
}

private struct BraunOverlayOptionRow: View {
    let option: BraunDropdownOverlayOption
    let onTap: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Circle()
                    .fill(option.isSelected ? LinenTheme.clay : LinenTheme.line)
                    .frame(width: 6.5, height: 6.5)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(option.title)
                            .font(option.isSelected ? DITFont.semibold(12) : DITFont.medium(12))
                            .foregroundColor(LinenTheme.ink)
                            .lineLimit(1)
                        if let badge = option.badge, !badge.isEmpty {
                            Text(badge)
                                .font(DITFont.medium(9.5))
                                .foregroundColor(option.isSelected ? LinenTheme.clay : LinenTheme.ink2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(option.isSelected ? LinenTheme.claySoft : LinenTheme.sunken)
                                .clipShape(Capsule())
                        }
                    }
                    if let sub = option.subtitle, !sub.isEmpty {
                        Text(sub)
                            .font(DITFont.regular(10))
                            .foregroundColor(LinenTheme.ink2)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if option.isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(LinenTheme.clay)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        option.isSelected
                            ? LinenTheme.claySoft
                            : (isHovering ? LinenTheme.sunken : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

// MARK: - Glazed Ceramic Dropdown Trigger

struct BraunDropdownOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let subtitle: String?
    let badge: String?

    var id: Value { value }

    init(value: Value, title: String, subtitle: String? = nil, badge: String? = nil) {
        self.value = value
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
    }
}

struct BraunDropdownSection<Value: Hashable>: Identifiable {
    let id: String
    let title: String?
    let options: [BraunDropdownOption<Value>]

    init(id: String? = nil, title: String? = nil, options: [BraunDropdownOption<Value>]) {
        self.id = id ?? (title ?? UUID().uuidString)
        self.title = title
        self.options = options
    }
}

enum BraunDropdownStyle {
    case formField
    case compactPill(prefix: String, highlight: Bool = false)
}

struct BraunDropdown<Value: Hashable>: View {
    let displayValue: String
    let selection: Value
    let sections: [BraunDropdownSection<Value>]
    let style: BraunDropdownStyle
    var isDisabled: Bool = false
    var isSnapshotPreview: Bool = false
    var popoverWidth: CGFloat = 290
    var footerAction: BraunDropdownFooterAction? = nil
    let onSelect: (Value) -> Void

    @Environment(\.braunDropdownManager) private var manager
    @State private var dropdownID = UUID().uuidString
    @State private var anchorRect: CGRect = .zero
    @State private var isHoveringTrigger = false

    private var isOpen: Bool {
        manager?.activeID == dropdownID
    }

    init(
        displayValue: String,
        selection: Value,
        options: [BraunDropdownOption<Value>],
        style: BraunDropdownStyle = .formField,
        isDisabled: Bool = false,
        isSnapshotPreview: Bool = false,
        popoverWidth: CGFloat = 272,
        footerAction: BraunDropdownFooterAction? = nil,
        onSelect: @escaping (Value) -> Void
    ) {
        self.displayValue = displayValue
        self.selection = selection
        self.sections = [BraunDropdownSection(id: "default", title: nil, options: options)]
        self.style = style
        self.isDisabled = isDisabled
        self.isSnapshotPreview = isSnapshotPreview
        self.popoverWidth = popoverWidth
        self.footerAction = footerAction
        self.onSelect = onSelect
    }

    init(
        displayValue: String,
        selection: Value,
        sections: [BraunDropdownSection<Value>],
        style: BraunDropdownStyle = .formField,
        isDisabled: Bool = false,
        isSnapshotPreview: Bool = false,
        popoverWidth: CGFloat = 300,
        footerAction: BraunDropdownFooterAction? = nil,
        onSelect: @escaping (Value) -> Void
    ) {
        self.displayValue = displayValue
        self.selection = selection
        self.sections = sections
        self.style = style
        self.isDisabled = isDisabled
        self.isSnapshotPreview = isSnapshotPreview
        self.popoverWidth = popoverWidth
        self.footerAction = footerAction
        self.onSelect = onSelect
    }

    var body: some View {
        Button(action: {
            guard !isDisabled && !isSnapshotPreview else { return }
            let overlaySections = sections.enumerated().map { secIdx, sec in
                BraunDropdownOverlaySection(
                    id: "\(sec.id)-\(secIdx)",
                    title: sec.title,
                    options: sec.options.enumerated().map { optIdx, opt in
                        BraunDropdownOverlayOption(
                            id: "\(secIdx)-\(optIdx)-\(opt.title)",
                            title: opt.title,
                            subtitle: opt.subtitle,
                            badge: opt.badge,
                            isSelected: opt.value == selection,
                            action: { onSelect(opt.value) }
                        )
                    }
                )
            }
            manager?.toggle(
                id: dropdownID,
                anchorRect: anchorRect,
                width: popoverWidth,
                sections: overlaySections,
                footerAction: footerAction
            )
        }) {
            triggerBody
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHoveringTrigger = $0 }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        anchorRect = geo.frame(in: .named("BraunDropdownRoot"))
                    }
                    .onChange(of: geo.frame(in: .named("BraunDropdownRoot"))) { newRect in
                        anchorRect = newRect
                    }
            }
        )
    }

    @ViewBuilder
    private var triggerBody: some View {
        switch style {
        case .formField:
            HStack(spacing: 6) {
                Text(displayValue)
                    .font(DITFont.medium(12))
                    .foregroundColor(isDisabled ? LinenTheme.ink2 : LinenTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(isOpen ? LinenTheme.clay : LinenTheme.ink3)
            }
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(
                LinearGradient(
                    colors: [Color.white, isHoveringTrigger && !isDisabled ? LinenTheme.hex(0xFAF9F6) : LinenTheme.hex(0xF5F5F1)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(
                        isOpen ? LinenTheme.clay.opacity(0.75) : LinenTheme.line,
                        lineWidth: isOpen ? 1.3 : 1
                    )
            )
            .shadow(color: LinenTheme.shadow.opacity(0.04), radius: 2, y: 1)

        case .compactPill(let prefix, let highlight):
            HStack(spacing: 5) {
                if !prefix.isEmpty {
                    Text(prefix)
                        .font(DITFont.regular(11))
                        .foregroundColor(LinenTheme.ink3)
                }
                Text(displayValue)
                    .font(DITFont.semibold(11.5))
                    .foregroundColor(highlight ? LinenTheme.clay : LinenTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(isOpen ? LinenTheme.clay : LinenTheme.ink3)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                LinearGradient(
                    colors: [Color.white, LinenTheme.hex(0xF4F4F0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isOpen ? LinenTheme.clay.opacity(0.7) : LinenTheme.line, lineWidth: 1)
            )
            .shadow(color: LinenTheme.shadow.opacity(0.04), radius: 2, y: 1)
        }
    }
}

// MARK: - Glazed Ceramic Segmented Control (Porcelain Keycap inside Recessed Well)

struct BraunSegmentItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String

    var id: Value { value }
}

enum BraunSegmentedStyle {
    case equalWidthTray
    case compactPills
}

struct BraunSegmentedControl<Value: Hashable>: View {
    let items: [BraunSegmentItem<Value>]
    let selection: Value
    var style: BraunSegmentedStyle = .equalWidthTray
    var isDisabled: Bool = false
    let onSelect: (Value) -> Void

    var body: some View {
        switch style {
        case .equalWidthTray:
            HStack(spacing: 3) {
                ForEach(items) { item in
                    let active = (item.value == selection)
                    Button(action: {
                        if !isDisabled {
                            withAnimation(.easeOut(duration: 0.14)) {
                                onSelect(item.value)
                            }
                        }
                    }) {
                        Text(item.title)
                            .font(active ? DITFont.semibold(11.5) : DITFont.medium(11.5))
                            .foregroundColor(active ? LinenTheme.ink : LinenTheme.ink2)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                Group {
                                    if active {
                                        LinearGradient(
                                            colors: [Color.white, LinenTheme.hex(0xF6F6F2)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    } else {
                                        Color.clear
                                    }
                                }
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(active ? LinenTheme.line : Color.clear, lineWidth: 0.8)
                            )
                            .shadow(color: active ? LinenTheme.shadow.opacity(0.07) : .clear, radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                }
            }
            .padding(3)
            .background(LinenTheme.sunken)
            .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .strokeBorder(LinenTheme.hair, lineWidth: 1)
            )

        case .compactPills:
            HStack(spacing: 3) {
                ForEach(items) { item in
                    let active = (item.value == selection)
                    Button(action: {
                        if !isDisabled {
                            withAnimation(.easeOut(duration: 0.14)) {
                                onSelect(item.value)
                            }
                        }
                    }) {
                        Text(item.title)
                            .font(active ? DITFont.semibold(11) : DITFont.medium(11))
                            .foregroundColor(active ? LinenTheme.ink : LinenTheme.ink2)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Group {
                                    if active {
                                        LinearGradient(
                                            colors: [Color.white, LinenTheme.hex(0xF6F6F2)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    } else {
                                        Color.clear
                                    }
                                }
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .strokeBorder(active ? LinenTheme.line : Color.clear, lineWidth: 0.8)
                            )
                            .shadow(color: active ? LinenTheme.shadow.opacity(0.07) : .clear, radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                }
            }
            .padding(2.5)
            .background(LinenTheme.sunken)
            .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(LinenTheme.hair, lineWidth: 1)
            )
        }
    }
}

struct BraunCheckToggle: View {
    let title: String
    let isOn: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(DITFont.medium(11.5))
                .foregroundColor(LinenTheme.ink2)
            LinenSwitch(isOn: isOn, isDisabled: isDisabled, action: action)
        }
    }
}

import SwiftUI

// MARK: - Unified Braun Ceramic White Palette & Surface Modifiers

enum BraunTheme {
    static let windowTopBg = Color(red: 0.968, green: 0.964, blue: 0.948)   // #F7F6F2
    static let windowBg = Color(red: 0.957, green: 0.953, blue: 0.937)      // #F4F3EF
    static let windowBotBg = Color(red: 0.937, green: 0.929, blue: 0.906)   // #EFECE7
    static let sidebarBg = Color(red: 0.929, green: 0.922, blue: 0.898)     // #EDEBE5
    static let slotFill = Color(red: 0.925, green: 0.918, blue: 0.898)      // #ECEAE5
    static let cardFill = Color(red: 0.982, green: 0.978, blue: 0.968)      // #FAF9F7
    static let dividerLine = Color(red: 0.855, green: 0.847, blue: 0.820)   // #DAD8D1
    static let borderLight = Color(red: 0.875, green: 0.867, blue: 0.843)   // #DFDDD7
    static let textPrimary = Color(red: 0.114, green: 0.114, blue: 0.122)   // #1D1D1F
    static let textSecondary = Color(red: 0.44, green: 0.43, blue: 0.40)    // #706E67
    static let braunOrange = Color(red: 0.878, green: 0.337, blue: 0.106)   // #E0561B
    static let statusGreen = Color(red: 0.13, green: 0.65, blue: 0.34)
    static let alertRed = Color(red: 0.85, green: 0.22, blue: 0.16)
}

struct RecessedSlotModifier: ViewModifier {
    var cornerRadius: CGFloat = 11
    var isSelected: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(BraunTheme.slotFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                isSelected ? BraunTheme.braunOrange.opacity(0.68) : Color(red: 0.80, green: 0.785, blue: 0.75),
                                Color.white.opacity(0.95)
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
    var cornerRadius: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(BraunTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(BraunTheme.borderLight, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.06), radius: 4, x: 0, y: 2)
    }
}

extension View {
    func recessedSlot(cornerRadius: CGFloat = 11, isSelected: Bool = false) -> some View {
        modifier(RecessedSlotModifier(cornerRadius: cornerRadius, isSelected: isSelected))
    }

    func ceramicCard(cornerRadius: CGFloat = 10) -> some View {
        modifier(CeramicCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - 120fps In-Window GPU Dropdown Overlay Host (Zero NSPopover Delay)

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
        withAnimation(.interactiveSpring(response: 0.15, dampingFraction: 0.88)) {
            self.activeID = id
        }
    }

    func dismiss() {
        guard activeID != nil else { return }
        withAnimation(.easeOut(duration: 0.11)) {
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
                            // Instant hit-dismiss backdrop inside window/sheet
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
        let estHeight = min(312.0, CGFloat(totalRows) * 32.0 + CGFloat(sectionHeaders) * 20.0 + (manager.footerAction != nil ? 40.0 : 16.0))
        let panelW = min(manager.menuWidth, max(200, containerSize.width - 16))
        let spaceBelow = containerSize.height - manager.anchorRect.maxY - 10
        let openAbove = spaceBelow < estHeight && manager.anchorRect.minY > estHeight + 16
        let posX = max(8, min(containerSize.width - panelW - 8, manager.anchorRect.minX))
        let posY = openAbove
            ? max(8, manager.anchorRect.minY - estHeight - 5)
            : min(containerSize.height - estHeight - 8, manager.anchorRect.maxY + 5)

        let listBody = VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(manager.sections.enumerated()), id: \.element.id) { secIdx, section in
                if let secTitle = section.title, !secTitle.isEmpty {
                    Text(secTitle)
                        .font(DITFont.semibold(10))
                        .foregroundColor(BraunTheme.textSecondary)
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
                        .fill(BraunTheme.dividerLine)
                        .frame(height: 1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
            }
        }
        .padding(7)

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
                    .fill(BraunTheme.dividerLine)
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
                    .foregroundColor(BraunTheme.braunOrange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: panelW)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(BraunTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(BraunTheme.borderLight, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
        .compositingGroup()
        .offset(x: posX, y: posY)
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: openAbove ? .bottomLeading : .topLeading)))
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
                    .fill(option.isSelected ? BraunTheme.braunOrange : Color(red: 0.78, green: 0.77, blue: 0.74))
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(option.title)
                            .font(option.isSelected ? DITFont.semibold(12) : DITFont.medium(12))
                            .foregroundColor(BraunTheme.textPrimary)
                            .lineLimit(1)
                        if let badge = option.badge, !badge.isEmpty {
                            Text(badge)
                                .font(DITFont.medium(9.5))
                                .foregroundColor(option.isSelected ? BraunTheme.braunOrange : BraunTheme.textSecondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(BraunTheme.slotFill)
                                .clipShape(Capsule())
                        }
                    }
                    if let sub = option.subtitle, !sub.isEmpty {
                        Text(sub)
                            .font(DITFont.regular(10))
                            .foregroundColor(BraunTheme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if option.isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(BraunTheme.braunOrange)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        option.isSelected
                            ? BraunTheme.braunOrange.opacity(0.09)
                            : (isHovering ? BraunTheme.slotFill : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

// MARK: - Unified Custom Braun Dropdown Trigger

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
        .onHover { hovering in
            isHoveringTrigger = hovering
        }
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
                    .font(DITFont.medium(11.5))
                    .foregroundColor(isDisabled ? BraunTheme.textSecondary : BraunTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(isOpen ? BraunTheme.braunOrange : BraunTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isHoveringTrigger && !isDisabled ? Color.white : BraunTheme.cardFill)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isOpen ? BraunTheme.braunOrange.opacity(0.75) : BraunTheme.borderLight,
                        lineWidth: isOpen ? 1.3 : 1
                    )
            )
            .shadow(color: Color.black.opacity(0.03), radius: 1.5, y: 1)

        case .compactPill(let prefix, let highlight):
            HStack(spacing: 4) {
                Text(prefix)
                    .font(DITFont.regular(10.5))
                    .foregroundColor(BraunTheme.textSecondary)
                Text(displayValue)
                    .font(DITFont.semibold(11))
                    .foregroundColor(highlight ? BraunTheme.braunOrange : BraunTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(isOpen ? BraunTheme.braunOrange : BraunTheme.textSecondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .recessedSlot(cornerRadius: 7, isSelected: isOpen)
        }
    }
}

// MARK: - Unified Braun Segmented Control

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
            HStack(spacing: 4) {
                ForEach(items) { item in
                    let active = (item.value == selection)
                    Button(action: {
                        if !isDisabled { onSelect(item.value) }
                    }) {
                        Text(item.title)
                            .font(active ? DITFont.semibold(11) : DITFont.medium(11))
                            .foregroundColor(active ? .white : BraunTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(active ? BraunTheme.braunOrange : BraunTheme.cardFill)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(active ? BraunTheme.braunOrange : BraunTheme.borderLight, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                }
            }

        case .compactPills:
            HStack(spacing: 4) {
                ForEach(items) { item in
                    let active = (item.value == selection)
                    Button(action: {
                        if !isDisabled { onSelect(item.value) }
                    }) {
                        Text(item.title)
                            .font(active ? DITFont.semibold(10.5) : DITFont.regular(10.5))
                            .foregroundColor(active ? .white : BraunTheme.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(active ? BraunTheme.braunOrange : BraunTheme.cardFill)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(active ? BraunTheme.braunOrange : BraunTheme.borderLight, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                }
            }
        }
    }
}

// MARK: - Unified Braun Checkbox Toggle Pill

struct BraunCheckToggle: View {
    let title: String
    let isOn: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: {
            if !isDisabled { action() }
        }) {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 11.5))
                    .foregroundColor(isOn ? BraunTheme.braunOrange : BraunTheme.textSecondary)
                Text(title)
                    .font(isOn ? DITFont.semibold(11) : DITFont.medium(11))
                    .foregroundColor(isOn ? BraunTheme.braunOrange : BraunTheme.textSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(BraunTheme.cardFill)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isOn ? BraunTheme.braunOrange.opacity(0.6) : BraunTheme.borderLight, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

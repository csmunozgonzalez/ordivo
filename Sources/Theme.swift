import SwiftUI
import AppKit

// MARK: - Brand

/// Brand palette derived directly from Prototipo 1 ("Carpeta Inteligente Translúcida"):
/// Obsidian slate glass + electric cyan (#22D3EE) + iris violet (#7C5CFF) + warm coral (#FF7A59)
enum OrdivoTheme {
    static let cyan = Color(red: 0.13, green: 0.83, blue: 0.93)
    static let iris = Color(red: 0.49, green: 0.36, blue: 1.0)
    static let coral = Color(red: 1.0, green: 0.48, blue: 0.35)
    static let obsidian = Color(red: 0.08, green: 0.10, blue: 0.15)

    static let brandGradient = LinearGradient(
        colors: [cyan, iris],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let prismGradient = LinearGradient(
        colors: [cyan, iris, coral],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let glassBorder = LinearGradient(
        colors: [cyan.opacity(0.45), iris.opacity(0.35), coral.opacity(0.25)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let text = Color(hex: "F3F5FB")
    static let ink = Color(hex: "0B1018")
    static let hairline = Color.white.opacity(0.09)
    /// Something that waits for the user's answer, in any section.
    static let doubt = Color(hex: "FF9C80")
}

/// Every section has its own light: the background, the glow behind it and one accent for its main action.
struct SectionLook: Equatable {
    let background: Color
    let glow: Color
    let accent: Color
    let soft: Color   // secondary text: readable on that background

    static let home = SectionLook(background: Color(hex: "131A34"), glow: Color(hex: "5468D6").opacity(0.30),
                                  accent: Color(hex: "4FD9EF"), soft: Color(hex: "C3CBE4"))
    static let organize = SectionLook(background: Color(hex: "0F2A33"), glow: Color(hex: "22968C").opacity(0.40),
                                      accent: Color(hex: "58DDC4"), soft: Color(hex: "B4C8CE"))
    static let search = SectionLook(background: Color(hex: "10264A"), glow: Color(hex: "3C82E6").opacity(0.36),
                                    accent: Color(hex: "86C0FF"), soft: Color(hex: "B7C7E2"))
    static let people = SectionLook(background: Color(hex: "33203A"), glow: Color(hex: "D65C68").opacity(0.40),
                                    accent: Color(hex: "FFA48A"), soft: Color(hex: "DCC6D6"))
    static let space = SectionLook(background: Color(hex: "251C4A"), glow: Color(hex: "7E54E6").opacity(0.46),
                                   accent: Color(hex: "B7A3FF"), soft: Color(hex: "C9C2DF"))
    static let history = SectionLook(background: Color(hex: "2E2420"), glow: Color(hex: "C98A3C").opacity(0.34),
                                     accent: Color(hex: "FFCB7D"), soft: Color(hex: "D8CABB"))
    static let settings = SectionLook(background: Color(hex: "1B2030"), glow: Color(hex: "6E7FB4").opacity(0.28),
                                      accent: Color(hex: "A9BCF2"), soft: Color(hex: "B9C1D6"))
}

private struct SectionLookKey: EnvironmentKey { static let defaultValue = SectionLook.home }
extension EnvironmentValues {
    var look: SectionLook {
        get { self[SectionLookKey.self] }
        set { self[SectionLookKey.self] = newValue }
    }
}

/// The window behind everything. Changing section melts one light into the next.
struct SectionBackground: View {
    let look: SectionLook

    var body: some View {
        ZStack {
            look.background
            GeometryReader { geo in
                RadialGradient(colors: [look.glow, .clear], center: UnitPoint(x: 0.82, y: 0.12),
                               startRadius: 0, endRadius: max(720, geo.size.width * 0.66))
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Buttons

/// The one main action of a screen: a light pill with dark ink. Smaller control sizes give a smaller pill.
struct PrimaryPill: ButtonStyle {
    var big = false
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View { Face(big: big, tint: tint, configuration: configuration) }

    private struct Face: View {
        let big: Bool
        let tint: Color?
        let configuration: ButtonStyleConfiguration
        @Environment(\.look) private var look
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @State private var hovering = false

        private var small: Bool { controlSize == .small || controlSize == .mini }

        var body: some View {
            let color = tint ?? look.accent
            configuration.label
                .lineLimit(1)
                .font(.system(size: big ? 18 : (small ? 12 : 14), weight: .semibold))
                .foregroundStyle(OrdivoTheme.ink)
                .padding(.horizontal, big ? 36 : (small ? 12 : 20))
                .frame(minHeight: big ? 56 : (small ? 26 : 38))
                .background(color, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                .brightness(configuration.isPressed ? -0.08 : (hovering && isEnabled ? 0.05 : 0))
                .shadow(color: color.opacity(big && isEnabled ? (hovering ? 0.55 : 0.38) : 0), radius: 22, y: 12)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .saturation(isEnabled ? 1 : 0.2)
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Capsule())
                .animation(.easeOut(duration: 0.14), value: hovering)
                .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

/// Everything that is not the main action.
struct GhostPill: ButtonStyle {
    var big = false
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View { Face(big: big, tint: tint, configuration: configuration) }

    private struct Face: View {
        let big: Bool
        let tint: Color?
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @State private var hovering = false

        private var small: Bool { controlSize == .small || controlSize == .mini }

        var body: some View {
            configuration.label
                .lineLimit(1)
                .font(.system(size: big ? 17 : (small ? 12 : 14), weight: .medium))
                .foregroundStyle(tint ?? OrdivoTheme.text)
                .padding(.horizontal, big ? 26 : (small ? 11 : 18))
                .frame(minHeight: big ? 56 : (small ? 26 : 38))
                .background(Color.white.opacity(configuration.isPressed ? 0.16 : (hovering && isEnabled ? 0.10 : 0.03)), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Capsule())
                .animation(.easeOut(duration: 0.14), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// A menu that looks like the ghost buttons next to it.
struct PillMenu<Content: View>: View {
    let title: String
    var icon: String? = nil
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    private var small: Bool { controlSize == .small || controlSize == .mini }

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon) }
                if !title.isEmpty { Text(title).lineLimit(1) }
                Image(systemName: "chevron.down").font(.system(size: small ? 8 : 9, weight: .bold)).opacity(0.7)
            }
            .font(.system(size: small ? 12 : 14, weight: .medium))
            .foregroundStyle(OrdivoTheme.text)
            .padding(.horizontal, small ? 11 : 16)
            .frame(minHeight: small ? 26 : 38)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .background(Color.white.opacity(hovering && isEnabled ? 0.10 : 0.03), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .opacity(isEnabled ? 1 : 0.45)
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

// MARK: - Surfaces

extension View {
    /// A pane of glass: barely lighter than the background, with light on its upper edge.
    func glass(radius: CGFloat = 22) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.075))
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.20), radius: 26, y: 18)
        }
    }

    /// A quiet text field on glass, for plain text fields.
    func glassField(radius: CGFloat = 11) -> some View {
        background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }
}

struct GlassTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).padding(.horizontal, 11).frame(height: 32).glassField()
    }
}

extension View {
    /// The look of a section for a sheet that opens over it.
    func sheetLook(_ look: SectionLook) -> some View {
        buttonStyle(GhostPill())
            .font(.system(size: 13.5))
            .scrollContentBackground(.hidden)
            .background(SectionBackground(look: look))
            .environment(\.look, look)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(OrdivoTheme.text)
            .tint(look.accent)
    }
}

/// GroupBox as a glass card, so the settings screens share the look without being rewritten.
struct GlassGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            configuration.label.font(.system(size: 16, weight: .semibold))
            configuration.content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }
}

/// Round checkbox that takes the color of the section.
struct DotCheck: ToggleStyle {
    /// Without a visible label it still has one for VoiceOver.
    var showsLabel = true
    @Environment(\.look) private var look

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(configuration.isOn ? 0 : 0.5), lineWidth: 1.5)
                        .background(configuration.isOn ? look.accent : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(OrdivoTheme.ink)
                    }
                }
                .frame(width: 19, height: 19)
                if showsLabel { configuration.label }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Title of a section, with its actions on the right.
struct ScreenHeader<Actions: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var actions: () -> Actions
    @Environment(\.look) private var look

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.8)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 15))
                        .foregroundStyle(look.soft)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10, content: actions).fixedSize()
        }
    }
}

extension ScreenHeader where Actions == EmptyView {
    init(title: String, subtitle: String? = nil) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// Tabs inside a section.
struct PillTabs<Value: Hashable>: View {
    struct Tab { let value: Value; let title: String; var count: Int? = nil; var tint: Color? = nil }
    let tabs: [Tab]
    @Binding var selection: Value
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.value) { tab in
                let on = tab.value == selection
                Button { selection = tab.value } label: {
                    HStack(spacing: 7) {
                        Text(tab.title)
                        if let count = tab.count {
                            Text(count.formatted()).monospacedDigit().foregroundStyle(tab.tint ?? look.soft)
                        }
                    }
                    .font(.system(size: 13.5, weight: on ? .semibold : .medium))
                    .foregroundStyle(on ? OrdivoTheme.text : look.soft)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Color.white.opacity(on ? 0.13 : 0), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.black.opacity(0.16), in: Capsule())
        .fixedSize()
    }
}

/// What a section says when it has nothing to show, or while it works.
struct EmptyNotice<Extra: View>: View {
    var icon: String? = nil
    let title: String
    let detail: String
    @ViewBuilder var extra: () -> Extra
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 12) {
            if let icon {
                Image(systemName: icon).font(.system(size: 44, weight: .light)).foregroundStyle(look.accent).padding(.bottom, 4)
            } else {
                ProgressView().controlSize(.large).padding(.bottom, 4)
            }
            Text(title).font(.system(size: 22, weight: .semibold)).tracking(-0.3).multilineTextAlignment(.center)
            Text(detail).font(.system(size: 14)).foregroundStyle(look.soft).multilineTextAlignment(.center)
                .frame(maxWidth: 460).fixedSize(horizontal: false, vertical: true)
            extra().padding(.top, 8)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyNotice where Extra == EmptyView {
    init(icon: String? = nil, title: String, detail: String) { self.init(icon: icon, title: title, detail: detail) { EmptyView() } }
}

extension Int64 {
    /// "12,4 GB"
    var asFileSize: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

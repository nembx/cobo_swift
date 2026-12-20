import SwiftUI

enum AppTextSize: String, CaseIterable {
    case system, small, standard, large, extraLarge

    var label: String {
        switch self { case .system: "跟随系统"; case .small: "小"; case .standard: "标准"; case .large: "大"; case .extraLarge: "特大" }
    }

    func resolve(system: DynamicTypeSize) -> DynamicTypeSize {
        guard !system.isAccessibilitySize else { return system }
        switch self { case .system: return system; case .small: return .medium; case .standard: return .large; case .large: return .xLarge; case .extraLarge: return .xxxLarge }
    }
}

enum CoboDesign {
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
}

private struct FloatingSurface<Outline: InsettableShape>: ViewModifier {
    let outline: Outline
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(CoboDesign.surface, in: outline).overlay { outline.strokeBorder(.secondary.opacity(0.45), lineWidth: 1).allowsHitTesting(false) }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                content.glassEffect(.regular.interactive(interactive), in: outline)
            } else {
                legacy(content)
            }
            #else
            legacy(content)
            #endif
        }
    }

    private func legacy(_ content: Content) -> some View {
        content.background(.regularMaterial, in: outline).overlay { outline.strokeBorder(.primary.opacity(0.12), lineWidth: 1).allowsHitTesting(false) }
    }
}

private struct ReadingCardSurface: ViewModifier {
    let outlined: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let outline = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    if colorScheme == .dark {
                        outline.fill(CoboDesign.surface)
                    } else {
                        outline
                            .fill(CoboDesign.surface)
                            .shadow(color: Color.black.opacity(0.04), radius: 2, x: 0, y: 1)
                    }
                    if outlined {
                        outline.strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08),
                            lineWidth: 0.5
                        )
                    }
                }
            }
    }
}

extension View {
    func coboGlass(in outline: some InsettableShape, interactive: Bool = false) -> some View { modifier(FloatingSurface(outline: outline, interactive: interactive)) }

    func coboCardSurface(outlined: Bool = true) -> some View { modifier(ReadingCardSurface(outlined: outlined)) }

    func coboCardRow() -> some View {
        listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
            .listRowSeparator(.hidden)
            .listRowBackground(CoboDesign.canvas)
    }

    func coboReadingCard(outlined: Bool = true) -> some View {
        coboCardSurface(outlined: outlined).coboCardRow()
    }
}

import SwiftUI

// MARK: - Liquid Glass
//
// macOS 26 (Tahoe) ships Liquid Glass; earlier systems have no such material.
// Voanisa deploys to macOS 15, so "glass on Tahoe, the old look everywhere else"
// lives in this one file: callers write a single modifier and never repeat
// `#available`, and no page can end up half-converted.

extension View {
    /// A glass surface on macOS 26+, and the given style everywhere else.
    ///
    /// - Parameters:
    ///   - shape: the glass shape, usually matching the content's outline
    ///   - fallback: what older systems draw behind the content. Pass whatever
    ///     the view used before, and the fallback is pixel-identical to it
    ///   - interactive: whether the glass reacts to pointer and press
    @ViewBuilder
    func glassSurface<S: Shape, F: ShapeStyle>(
        in shape: S,
        fallback: F,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            background(fallback, in: shape)
        }
    }
}

/// A group of controls floating on glass, such as the transport buttons.
///
/// Only Liquid Glass adds padding and a capsule; older systems get the controls
/// exactly as they were, with no background and no extra spacing.
struct GlassControlCluster<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            content()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content()
        }
    }
}

/// A glass band behind a hovered row.
///
/// On macOS 26+ it is real Liquid Glass; earlier systems have no such material,
/// so it falls back to a faint tint. Either way it is only a background: the
/// row keeps its size, so sweeping the pointer never changes row height or
/// makes the list jump.
struct HoverGlassBackground<S: Shape>: View {
    let isActive: Bool
    let shape: S

    var body: some View {
        if #available(macOS 26.0, *) {
            if isActive {
                shape
                    .fill(.clear)
                    .glassEffect(.regular, in: shape)
                    .transition(.opacity)
            }
        } else {
            shape.fill(Color.primary.opacity(isActive ? 0.07 : 0))
        }
    }
}

/// The page behind a list on macOS 26+.
///
/// Not white: glass on pure white is nearly the same colour as the page, so
/// every surface disappears. `windowBackgroundColor` is no help either — on
/// macOS 27 it is pure white (255). `underPageBackgroundColor` is the soft grey
/// the system puts behind content (246), which is what lets a glass row and a
/// glass card read as glass.
struct GlassPageBackground: View {
    var body: some View {
        if #available(macOS 26.0, *) {
            Color(nsColor: .underPageBackgroundColor)
                .ignoresSafeArea()
        } else {
            Color.clear
        }
    }
}

extension View {
    /// Lets `GlassPageBackground` show through a `List` on macOS 26+, and leaves
    /// the list's own background exactly as it was on earlier systems.
    @ViewBuilder
    func glassPageList() -> some View {
        if #available(macOS 26.0, *) {
            scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

/// One settings section as a card.
///
/// Only used by the macOS 26+ layout (see `SettingsView`): the Form branch keeps
/// the system's grouped plates, exactly as before. The title sits outside the
/// card as a small caption, which is how the system styles grouped forms.
struct GlassCard<Content: View>: View {
    let title: LocalizedStringKey?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(in: RoundedRectangle(cornerRadius: 16), fallback: Color(white: 0.969))
        }
    }
}

/// A "title …… value" row for the card layouts.
///
/// An HStack rather than `LabeledContent`: outside a Form the latter puts its
/// value at the content's ideal width instead of the trailing edge, so the card
/// layout and the form layout would not line up.
struct ValueRow<Value: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var value: () -> Value

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            value()
                .foregroundStyle(.secondary)
        }
    }
}

/// The hairline between rows.
///
/// One definition, so every separator in a list uses the same colour: the
/// system separator at 45%, as Elysia draws it. At full strength it reads as a
/// hard white line on a white list, which is what this softness is for.
struct RowDivider: View {
    var body: some View {
        Divider()
            .opacity(0.45)
    }
}

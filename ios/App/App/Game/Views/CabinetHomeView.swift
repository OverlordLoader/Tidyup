import SwiftUI

// MARK: - Code-drawn apothecary cabinet (Package C-Design, §4A)
//
// The startup screen IS the workshop: a wooden apothecary cabinet with
// shelves, corked glass bottles, and brass fittings, filling the screen.
// Everything here is procedural — wood-tone gradients, shelf planks,
// brass shapes, glass/highlight shapes, liquid layers with a meniscus,
// shadows, warm-light overlays. No PNG assets: art wiring is NOT
// approved, so the cabinet is drawn in code and the supplied tidyup-art
// stays unwired.

/// Full-bleed dark-walnut cabinet wood: base gradient, horizontal plank
/// seams, faint grain streaks, warm lantern light from the top, and a
/// vignette so the edges sit back behind the cabinet furniture.
struct CabinetBackground: View {
    var body: some View {
        let theme = CabinetTheme.honeyOak
        return ZStack {
            LinearGradient(
                colors: [theme.backgroundTopColor, theme.backgroundMidColor,
                         theme.backgroundBottomColor],
                startPoint: .top, endPoint: .bottom)
            // Horizontal plank seams.
            VStack(spacing: 63) {
                ForEach(0..<8, id: \.self) { _ in
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.black.opacity(0.28))
                            .frame(height: 1.5)
                        Rectangle().fill(Color.white.opacity(0.06))
                            .frame(height: 1)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            // Faint vertical grain streaks.
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.white.opacity(0.035))
                        .frame(width: 4, height: 220)
                        .rotationEffect(.degrees([2.0, -2.0, 1.0, -1.0, 2.0, -2.0][i]))
                    Spacer()
                }
            }
            .padding(.horizontal, 30)
            .frame(maxHeight: .infinity, alignment: .top)
            .opacity(0.7)
            // Warm lantern light from the top center.
            RadialGradient(
                gradient: Gradient(colors: [
                    theme.warmLightColor.opacity(0.30), Color.clear]),
                center: .top, startRadius: 10, endRadius: 430)
            // Vignette: edges fall back.
            RadialGradient(
                gradient: Gradient(colors: [
                    Color.clear, Color.black.opacity(0.38)]),
                center: .center, startRadius: 190, endRadius: 540)
        }
        .ignoresSafeArea()
    }
}

/// The logo as a small brass plaque, not a giant flat title: engraved
/// dark text on a brass gradient, with screw dots at each end.
struct BrassPlaque: View {
    var body: some View {
        let theme = CabinetTheme.honeyOak
        return ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(
                    colors: [theme.brassLightColor, theme.brassMidColor,
                             theme.brassDeepColor, theme.brassPaleColor],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.brassDarkColor, lineWidth: 1.5)
            // Inner bevel line: a cheap depth cue on the brass.
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.30), lineWidth: 1)
                .padding(2.5)
            Text("Tidy Up!")
                .font(.system(size: 26, weight: .black, design: .rounded))
                .foregroundColor(theme.deepWoodColor)
                .accessibilityIdentifier("cabinet-plaque")
            HStack {
                Circle().fill(theme.brassDarkColor).frame(width: 6, height: 6)
                Spacer()
                Circle().fill(theme.brassDarkColor).frame(width: 6, height: 6)
            }
            .padding(.horizontal, 12)
        }
        .frame(width: 240, height: 46)
        .shadow(color: .black.opacity(0.45), radius: 4, x: 0, y: 3)
    }
}

/// One per-color symbol, drawn from the game's own ColorSymbol paths
/// (Models.swift), so the cabinet bottles carry the same shapes as the
/// board. The paths are built y-up, so the view flips them to y-down.
struct ColorSymbolView: View {
    var symbol: ColorSymbol
    var size: CGFloat
    /// Liquid color behind the symbol — only used for the crescent, whose
    /// path is a plain circle that the game cuts with a liquid-colored
    /// occluder (same trick here).
    var liquidColor: Color?

    var body: some View {
        Group {
            if symbol == .crescent {
                ZStack {
                    Path(symbol.path(in: CGRect(x: 0, y: 0, width: size, height: size)))
                        .fill(.white)
                    if let liquidColor {
                        Circle().fill(liquidColor)
                            .frame(width: size * 0.62, height: size * 0.62)
                            .offset(x: size * 0.22, y: -size * 0.18)
                    }
                }
            } else {
                Path(symbol.path(in: CGRect(x: 0, y: 0, width: size, height: size)))
                    .fill(.white)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(x: 1, y: -1)
    }
}

/// A corked glass potion bottle, drawn in code: shadow on the shelf,
/// glass with a highlight, glossy layered liquid with a meniscus arc on
/// the top surface, one symbol per layer, cork stopper. Tapping it
/// wobbles the bottle (spring keyframes) with a click + haptic — the
/// startup juice in §4A, not a dead control.
struct CabinetBottle: View {
    /// Liquid colors, bottom -> top.
    var colors: [Int]
    @ObservedObject private var display = DisplaySettings.shared

    @State private var wobbleTrigger = 0

    private struct Wobble: Equatable { var angle: CGFloat = 0; var lift: CGFloat = 0 }

    private let width: CGFloat = 52
    private let bodyHeight: CGFloat = 104
    private let layerHeight: CGFloat = 23.5

    var body: some View {
        let theme = CabinetTheme.honeyOak
        return Button {
            SoundManager.shared.play(.click)
            Haptics.tap()
            wobbleTrigger += 1
        } label: {
            ZStack(alignment: .bottom) {
                // Shadow on the shelf plank.
                Ellipse()
                    .fill(Color.black.opacity(0.4))
                    .frame(width: 44, height: 9)
                    .offset(y: 2)
                VStack(spacing: 0) {
                    // Cork stopper.
                    ZStack {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(LinearGradient(
                                colors: [theme.corkLightColor, theme.corkDarkColor],
                                startPoint: .top, endPoint: .bottom))
                            .frame(width: 22, height: 14)
                        VStack(spacing: 3) {
                            Rectangle().fill(Color.black.opacity(0.18)).frame(height: 1)
                            Rectangle().fill(Color.black.opacity(0.18)).frame(height: 1)
                        }
                        .frame(width: 20)
                    }
                    // Rim: a thin light line under the cork — the open
                    // mouth's edge, matching the board bottles.
                    Rectangle()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 30, height: 2)
                    // Glass body.
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(theme.glassTintColor.opacity(0.10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Color.white.opacity(0.45), lineWidth: 2))
                        // Layered liquid, clipped to the glass interior.
                        VStack(spacing: 0) {
                            ForEach(colors.reversed(), id: \.self) { id in
                                Rectangle()
                                    .fill(Palette.color(id: id).swiftUIColor)
                                    .frame(height: layerHeight)
                            }
                        }
                        .frame(width: 36, height: CGFloat(colors.count) * layerHeight,
                               alignment: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 5)
                        .padding(.horizontal, 5)
                        // Meniscus: light surface of the top color + a
                        // thin white gloss cap, matching the board
                        // bottles' two-part meniscus. The ellipse is
                        // bottom-aligned in the glass ZStack, so it must
                        // rise to the surface: liquid top sits (5pt inset
                        // + layers) above the glass bottom.
                        if let topId = colors.last {
                            Ellipse()
                                .fill(Color(uiColor: Palette.color(id: topId).lightSK))
                                .frame(width: 36, height: 6)
                                .offset(y: -(CGFloat(colors.count) * layerHeight) - 2)
                            Ellipse()
                                .fill(Color.white.opacity(0.75))
                                .frame(width: 25, height: 3)
                                .offset(y: -(CGFloat(colors.count) * layerHeight) - 4)
                        }
                        // One symbol per liquid layer — only in
                        // Color Assistance modes, matching the board
                        // (r2 review D6: home always drew glyphs).
                        if display.colorAssistance.showsSymbols {
                        VStack(spacing: 0) {
                            ForEach(colors.reversed(), id: \.self) { id in
                                ColorSymbolView(
                                    symbol: ColorCatalog.symbol(for: id),
                                    size: 14,
                                    liquidColor: Palette.color(id: id).swiftUIColor)
                                .frame(height: layerHeight)
                            }
                        }
                        .frame(width: 36, height: CGFloat(colors.count) * layerHeight,
                               alignment: .bottom)
                        .padding(.bottom, 5)
                        .padding(.horizontal, 5)
                        }
                        // Glass highlight: bright bar down the left side.
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.28))
                            .frame(width: 6, height: 68)
                            .offset(x: -13, y: -8)
                    }
                    .frame(width: 46, height: bodyHeight)
                }
            }
            .frame(width: width, height: 118)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Decorative bottle, \(colors.map { ColorCatalog.name(for: $0) }.joined(separator: ", "))")
        .keyframeAnimator(initialValue: Wobble(), trigger: wobbleTrigger) { content, value in
            content.rotationEffect(.degrees(value.angle)).offset(y: value.lift)
        } keyframes: { _ in
            KeyframeTrack(\.angle) {
                CubicKeyframe(-7, duration: 0.09)
                CubicKeyframe(6, duration: 0.12)
                CubicKeyframe(-4, duration: 0.12)
                CubicKeyframe(2, duration: 0.12)
                CubicKeyframe(0, duration: 0.15)
            }
            KeyframeTrack(\.lift) {
                CubicKeyframe(-4, duration: 0.12)
                CubicKeyframe(0, duration: 0.30)
            }
        }
    }
}

/// The cabinet's bottle shelf: a dark inset compartment with a warm glow,
/// a plank, and three half-filled bottles — a hint of the puzzle. Two
/// wooden doors slide open (default) or closed over the shelf, onto real
/// content: tapping either door slides both. Play is never covered — the
/// doors span only this compartment.
struct CabinetShelf: View {
    @State private var doorsOpen = true

    /// Three half-filled bottles, distinct colors per bottle. Each new
    /// hue sits beside its nearest neighbor (Cherry/Bubblegum,
    /// Mint/Lagoon) so the startup screenshot proves them apart.
    private let bottleSets = [[0, 8], [4, 9], [6, 7]]

    // 192pt, not 200: the parked doors span the compartment plus one
    // door-width each side, and the 330pt sideboard (Package C-L) leaves
    // the cabinet column just narrow enough that a 200pt compartment
    // parks the right door ~2pt under the sideboard. 192pt keeps the
    // doors clear with ~6pt to spare; the three 52pt bottles (180pt
    // with spacing) still fit with room.
    private let compartmentWidth: CGFloat = 192
    private let compartmentHeight: CGFloat = 150

    var body: some View {
        let theme = CabinetTheme.honeyOak
        let doorWidth = compartmentWidth / 2
        return ZStack {
            // Inset interior: dark wood + warm glow behind the bottles.
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(
                    colors: [theme.shelfInteriorTopColor, theme.deepWoodColor],
                    startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.black.opacity(0.35), lineWidth: 2)
            RadialGradient(
                gradient: Gradient(colors: [
                    theme.warmLightColor.opacity(0.22), Color.clear]),
                center: .center, startRadius: 10, endRadius: 130)
            // Vertical plank seams in the interior.
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { _ in
                    Rectangle().fill(Color.black.opacity(0.22)).frame(width: 1)
                    Spacer()
                }
            }
            .padding(.horizontal, 52)
            // Bottles on the plank.
            VStack(spacing: 0) {
                Spacer(minLength: 10)
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(bottleSets.indices, id: \.self) { i in
                        CabinetBottle(colors: bottleSets[i])
                            .accessibilityIdentifier("cabinet-bottle-\(i)")
                    }
                }
                // Shelf plank.
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LinearGradient(
                            colors: [theme.plankLightColor, theme.plankDarkColor],
                            startPoint: .top, endPoint: .bottom))
                        .frame(height: 12)
                    Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            // Sliding double doors, parked over the flanking wood when open.
            HStack(spacing: 0) {
                cabinetDoor(knobLeading: false)
                    .offset(x: doorsOpen ? -(doorWidth + 2) : 0)
                cabinetDoor(knobLeading: true)
                    .offset(x: doorsOpen ? doorWidth + 2 : 0)
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: doorsOpen)
        }
        .frame(width: compartmentWidth, height: compartmentHeight)
    }

    /// One of the double doors. The knob sits on the inner (meeting)
    /// edge, as on a real double door: `knobLeading` is true for the
    /// right door, false for the left.
    private func cabinetDoor(knobLeading: Bool) -> some View {
        let theme = CabinetTheme.honeyOak
        return Button {
            SoundManager.shared.play(.click)
            Haptics.tap()
            doorsOpen.toggle()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(
                        colors: [theme.doorTopColor, theme.darkWalnutColor],
                        startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 12)
                    .stroke(theme.edgeWoodColor, lineWidth: 2)
                // Vertical grain.
                HStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { _ in
                        Rectangle().fill(Color.black.opacity(0.18)).frame(width: 1)
                        Spacer()
                    }
                }
                .padding(.horizontal, 34)
                // Brass knob on the inner edge.
                Circle()
                    .fill(LinearGradient(
                        colors: [theme.brassLightColor, theme.brassDeepColor],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.4), radius: 1, x: 0, y: 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: knobLeading ? .leading : .trailing)
                    .padding(.horizontal, 14)
            }
            .frame(width: compartmentWidth / 2, height: compartmentHeight)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("cabinet-door")
        .accessibilityLabel(doorsOpen ? "Close cabinet doors" : "Open cabinet doors")
    }
}

/// The Play action as a wooden sign: wood gradient, dark border, brass
/// nails at the corners, big title + a live progress subtitle.
struct WoodSignButton: View {
    var title: String
    var subtitle: String
    var action: () -> Void

    var body: some View {
        let theme = CabinetTheme.honeyOak
        return Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(LinearGradient(
                        colors: [theme.signTopColor, theme.signBottomColor],
                        startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 16)
                    .stroke(theme.deepWoodColor, lineWidth: 2)
                VStack(spacing: 2) {
                    Text(title)
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(.vertical, 10)
            }
            // Brass nails at the corners. They live in an overlay so
            // their maxWidth/maxHeight: .infinity frames position them
            // without driving the sign's size: inside the ZStack they
            // stretched the sign to fill its column (~170pt of empty
            // wood). In the overlay the sign hugs its content (~70pt).
            .overlay {
                ZStack {
                    ForEach(0..<4, id: \.self) { i in
                        let align: Alignment = [
                            .topLeading, .topTrailing,
                            .bottomLeading, .bottomTrailing][i]
                        Circle()
                            .fill(LinearGradient(
                                colors: [theme.brassLightColor, theme.brassDeepColor],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 7, height: 7)
                            .frame(maxWidth: .infinity, maxHeight: .infinity,
                                   alignment: align)
                            .padding(10)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        // Fixed height: the sign is a prominent wooden BUTTON (~88pt),
        // not a board. The label's shape-backed ZStack is flexible, so
        // without this the VStack split its leftover space between the
        // sign and the Spacer below it — the sign stretched to 200pt
        // (run 48305235907) even after the nails moved to an overlay.
        // The Spacer absorbs all the slack now.
        .frame(height: 88)
    }
}

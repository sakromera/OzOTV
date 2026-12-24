import SwiftUI
import UIKit
import VLCKit

// MARK: - Phase C: Ambient Dominant Color Extractor (Apple TV+ / Apple Music Glow)

@MainActor
@Observable
final class AmbientColorCache {
    static let shared = AmbientColorCache()

    private var cache: [String: Color] = [:]
    private var inFlight: Set<String> = []

    func color(for url: URL?) -> Color? {
        guard let key = url?.absoluteString else { return nil }
        return cache[key]
    }

    func warmColor(for url: URL?) async -> Color? {
        guard let url else { return nil }
        let key = url.absoluteString
        if let existing = cache[key] { return existing }
        guard !inFlight.contains(key) else { return nil }
        inFlight.insert(key)
        defer { inFlight.remove(key) }

        // Reuse the already-decoded bitmap from OzArtworkCache instead of triggering a duplicate network download
        let resolvedImage: UIImage?
        if let hit = OzArtworkCache.shared.cachedImageForAnyTier(url: url) {
            resolvedImage = hit
        } else {
            let loaded = await OzArtworkCache.shared.loadImage(urls: [url], maxPixelSize: 520)
            resolvedImage = loaded.image
        }
        guard let cgImage = resolvedImage?.cgImage else { return nil }
        let extracted: (r: Double, g: Double, b: Double)? = await Task.detached(priority: .utility) {
            Self.extractDominantRGB(from: cgImage)
        }.value
        guard let rgb = extracted else { return nil }
        let color = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        if cache.count > 120 { cache.removeAll(keepingCapacity: true) }
        cache[key] = color
        return color
    }

    private nonisolated static func extractDominantRGB(from cgImage: CGImage) -> (r: Double, g: Double, b: Double)? {
        let size = 8
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var rSum = 0.0, gSum = 0.0, bSum = 0.0, weightSum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            // Favor vibrant mid-bright pixels over pure black/white letterbox bars
            let weight = 0.15 + sat * 2.5 + (maxC > 0.12 && maxC < 0.92 ? 0.6 : 0.0)
            rSum += r * weight
            gSum += g * weight
            bSum += b * weight
            weightSum += weight
        }
        guard weightSum > 0 else { return nil }
        let r = min(max((rSum / weightSum) * 0.72, 0.05), 0.52)
        let g = min(max((gSum / weightSum) * 0.72, 0.07), 0.52)
        let b = min(max((bSum / weightSum) * 0.78, 0.12), 0.62)
        return (r, g, b)
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Phase B: Disney+-Style Smart Visual Hub Tile & Browser

struct SmartHubTile: View {
    let hub: SmartHub
    let count: Int
    var compact: Bool = false

    var body: some View {
        let accent = Color(hex: hub.accentHex)
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: compact ? 14 : 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.36), Color(red: 0.06, green: 0.08, blue: 0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: hub.icon)
                .font(.system(size: compact ? 24 : 42, weight: .bold))
                .foregroundStyle(accent.opacity(0.92))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(compact ? 10 : 16)

            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                Text(hub.title)
                    .font(.system(size: compact ? 14 : 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: compact ? 11 : 21, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            }
            .padding(compact ? 11 : 18)
        }
        .frame(width: compact ? 136 : 272, height: compact ? 78 : 142)
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 14 : 20, style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: compact ? 1 : 1.5)
        )
    }
}

struct SmartHubBrowserSheet: View {
    let match: SmartHubMatch
    var onClose: (() -> Void)? = nil
    let onSelectItem: (LibrarySection, StreamItem, [StreamItem]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @State private var sectionFilter: LibrarySection? = nil
    #if os(tvOS)
    @FocusState private var focusedItemKey: String?
    @State private var activeBackdropItem: (section: LibrarySection, item: StreamItem)?
    @State private var backdropDebounceTask: Task<Void, Never>?
    #endif

    private func closeHub() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private var availableSections: [LibrarySection] {
        var seen: [LibrarySection] = []
        for entry in match.items {
            if !seen.contains(entry.section) {
                seen.append(entry.section)
            }
        }
        return seen
    }

    private var filteredItems: [(section: LibrarySection, item: StreamItem)] {
        guard let sectionFilter else { return match.items }
        return match.items.filter { $0.section == sectionFilter }
    }

    var body: some View {
        #if os(tvOS)
        let accent = Color(hex: match.hub.accentHex)
        let baseDark = Color(red: 0.035, green: 0.045, blue: 0.075)
        let featured = activeBackdropItem ?? filteredItems.first

        ZStack {
            // 100% opaque base so the previous screen never bleeds through
            baseDark.ignoresSafeArea()

            // Subtle atmospheric backdrop tied to the currently focused title
            if let featured {
                GeometryReader { geo in
                    OzResilientImage(
                        urls: [featured.item.backdrop, featured.item.artwork],
                        contentMode: .fill
                    ) {
                        Color.clear
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .blur(radius: 26)
                    .opacity(0.30)
                    .id(featured.item.id)
                    .transition(.opacity)
                }
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.35), value: featured.item.id)
            }

            // Hub accent tint + heavy readability scrim
            LinearGradient(
                colors: [
                    accent.opacity(0.22),
                    baseDark.opacity(0.76),
                    baseDark.opacity(0.96)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 20) {
                    Button {
                        closeHub()
                    } label: {
                        Label(L10n.t("Back", language: lang), systemImage: "chevron.left")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))

                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accent.opacity(0.24))
                                .frame(width: 56, height: 56)
                            Image(systemName: match.hub.icon)
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(accent)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 12) {
                                Text(match.hub.title)
                                    .font(.system(size: 46, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(L10n.format("{1} titles", filteredItems.count.formatted(), language: lang))
                                    .font(.system(size: 23, weight: .bold, design: .rounded))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(accent.opacity(0.16), in: Capsule())
                            }

                            if let featured {
                                HStack(spacing: 10) {
                                    Text(TopShelfEntry.cleanDisplayTitle(featured.item.name))
                                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.90))
                                        .lineLimit(1)
                                    if let year = TopShelfEntry.inferReleaseYear(from: featured.item.name) {
                                        Text("· \(String(year))")
                                            .font(.system(size: 23, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.68))
                                    }
                                    if let rating = TopShelfEntry.formatRating(featured.item.rating) {
                                        Text("· ★ \(rating)")
                                            .font(.system(size: 23, weight: .bold))
                                            .foregroundStyle(.yellow)
                                    }
                                    if let quality = TopShelfEntry.inferQualityTags(from: featured.item.name).first {
                                        Text(quality)
                                            .font(.system(size: 17, weight: .heavy))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(accent, in: Capsule())
                                    }
                                }
                            }
                        }
                    }

                    Spacer(minLength: 20)

                    if availableSections.count > 1 {
                        HStack(spacing: 12) {
                            hubFilterButton(title: L10n.t("All", language: lang), isSelected: sectionFilter == nil, accent: accent) {
                                sectionFilter = nil
                            }
                            ForEach(availableSections) { sec in
                                hubFilterButton(title: sec.localizedName(in: lang), isSelected: sectionFilter == sec, accent: accent) {
                                    sectionFilter = sec
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 56)
                .padding(.top, 32)
                .focusSection()

                ScrollView(.vertical) {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 220, maximum: 260), spacing: 30)],
                        spacing: 34
                    ) {
                        ForEach(Array(filteredItems.enumerated()), id: \.offset) { _, entry in
                            let sameSectionQueue = filteredItems.filter { $0.section == entry.section }.map(\.item)
                            let ratingText = TopShelfEntry.formatRating(entry.item.rating)
                            let qualityTag = TopShelfEntry.inferQualityTags(from: entry.item.name).first
                            let focusKey = "\(entry.section.id)::\(entry.item.id)"
                            Button {
                                if onClose == nil { dismiss() }
                                onSelectItem(entry.section, entry.item, sameSectionQueue)
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    ZStack(alignment: .topLeading) {
                                        OzResilientImage(
                                            urls: [entry.item.artwork, entry.item.backdrop],
                                            contentMode: entry.section == .live ? .fit : .fill,
                                            fallbackTitle: entry.item.name,
                                            allowIMDbRescue: entry.section != .live
                                        ) {
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [accent.opacity(0.28), Color.white.opacity(0.06)],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .overlay(
                                                    Image(systemName: entry.section.icon)
                                                        .font(.system(size: 46, weight: .light))
                                                        .foregroundStyle(.white.opacity(0.55))
                                                )
                                        }
                                        .frame(height: entry.section == .live ? 165 : 310)
                                        .frame(maxWidth: .infinity)
                                        .background(entry.section == .live ? Color.white.opacity(0.06) : Color.clear)
                                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                                        if let qualityTag {
                                            Text(qualityTag)
                                                .font(.system(size: 18, weight: .heavy, design: .rounded))
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(accent, in: Capsule())
                                                .padding(10)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if let ratingText {
                                            Text(ratingText)
                                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                                .foregroundStyle(.yellow)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(.black.opacity(0.76), in: Capsule())
                                                .padding(10)
                                        }
                                    }

                                    Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.94))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
                                        .padding(.horizontal, 8)
                                        .padding(.bottom, 8)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                            .focused($focusedItemKey, equals: focusKey)
                        }
                    }
                    .padding(.horizontal, 56)
                    .padding(.vertical, 28)
                }
                .focusSection()
            }
        }
        .onChange(of: focusedItemKey) { _, newKey in
            guard let newKey else { return }
            backdropDebounceTask?.cancel()
            backdropDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                if let matched = filteredItems.first(where: { "\($0.section.id)::\($0.item.id)" == newKey }) {
                    activeBackdropItem = matched
                }
            }
        }
        .onChange(of: sectionFilter) { _, _ in
            activeBackdropItem = filteredItems.first
        }
        .onAppear {
            if activeBackdropItem == nil {
                activeBackdropItem = filteredItems.first
            }
        }
        .onExitCommand { closeHub() }
        #else
        NavigationStack {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: hubCardWidth), spacing: hubSpacing)],
                    spacing: hubSpacing
                ) {
                    ForEach(Array(filteredItems.enumerated()), id: \.offset) { _, entry in
                        let sameSectionQueue = filteredItems.filter { $0.section == entry.section }.map(\.item)
                        Button {
                            dismiss()
                            onSelectItem(entry.section, entry.item, sameSectionQueue)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                OzResilientImage(
                                    urls: [entry.item.artwork, entry.item.backdrop],
                                    contentMode: entry.section == .live ? .fit : .fill,
                                    fallbackTitle: entry.item.name,
                                    allowIMDbRescue: entry.section != .live
                                ) {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.white.opacity(0.08))
                                        .overlay(
                                            Image(systemName: entry.section.icon)
                                                .font(.title2)
                                                .foregroundStyle(.white.opacity(0.5))
                                        )
                                }
                                .frame(height: entry.section == .live ? hubLiveHeight : hubPosterHeight)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                    .font(hubTitleFont)
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .background(Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea())
            .navigationTitle(match.hub.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        #endif
    }

    #if os(tvOS)
    private func hubFilterButton(title: String, isSelected: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(isSelected ? .black : .white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(isSelected ? accent : Color.white.opacity(0.10))
                )
        }
        .buttonStyle(OzPillButtonStyle())
    }
    #else
    private let hubCardWidth: CGFloat = 112
    private let hubSpacing: CGFloat = 12
    private let hubPosterHeight: CGFloat = 168
    private let hubLiveHeight: CGFloat = 86
    private var hubTitleFont: Font { .caption.weight(.semibold) }
    #endif
}

// MARK: - Phase A (tvOS): Clean Focus Card Style, Collapsible Glass Left Sidebar & Dynamic Living Focus Stage

#if os(tvOS)
/// Custom tvOS card button style that replaces system `.card` chrome so rounded posters & tiles never show grey corner artifacts.
struct OzCardButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 18
    var focusScale: CGFloat = 1.05
    var fillOnFocus: Bool = false
    var focusBorderColor: Color = Color.white.opacity(0.95)

    func makeBody(configuration: Configuration) -> some View {
        BodyView(
            configuration: configuration,
            cornerRadius: cornerRadius,
            focusScale: focusScale,
            fillOnFocus: fillOnFocus,
            focusBorderColor: focusBorderColor
        )
    }

    private struct BodyView: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: Configuration
        let cornerRadius: CGFloat
        let focusScale: CGFloat
        let fillOnFocus: Bool
        let focusBorderColor: Color

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fillOnFocus && isFocused ? Color.white.opacity(0.09) : Color.clear)
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(isFocused ? focusBorderColor : Color.clear, lineWidth: 3.5)
                )
                .shadow(
                    color: isFocused ? .black.opacity(0.55) : .clear,
                    radius: isFocused ? 16 : 0,
                    y: isFocused ? 8 : 0
                )
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? focusScale : 1.0))
                .animation(.easeOut(duration: 0.14), value: isFocused)
                .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
                .focusEffectDisabled()
        }
    }
}

/// Custom tvOS pill button style that strips tvOS 26 system Liquid Glass expansion so focused pills never balloon over neighboring options.
struct OzPillButtonStyle: ButtonStyle {
    var drawsFocusRing: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, drawsFocusRing: drawsFocusRing)
    }

    private struct BodyView: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: Configuration
        let drawsFocusRing: Bool

        var body: some View {
            configuration.label
                .background(
                    Capsule()
                        .fill(drawsFocusRing && isFocused ? Color.white.opacity(0.18) : Color.clear)
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(drawsFocusRing && isFocused ? Color.white.opacity(0.96) : Color.clear, lineWidth: 2.5)
                )
                .shadow(
                    color: isFocused ? .black.opacity(0.45) : .clear,
                    radius: isFocused ? 8 : 0,
                    y: isFocused ? 4 : 0
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isFocused)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .focusEffectDisabled()
        }
    }
}

#if os(tvOS)
/// Compact circular close icon replacing oversized tvOS `.toolbar` Close pills.
struct OzTVCloseIconButton: View {
    var accessibilityLabel: String = "Close"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(OzPillButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

enum OzTVModalPresentationStyle {
    case fullScreen
    case inspector(width: CGFloat = 680)
    case dialog(width: CGFloat = 700)
}

/// Deterministic tvOS modal shell with explicit point typography and compact header chrome.
struct OzTVModalShell<TrailingHeader: View, Content: View>: View {
    let style: OzTVModalPresentationStyle
    let title: String
    var subtitle: String? = nil
    var onClose: (() -> Void)? = nil
    @ViewBuilder var trailingHeader: () -> TrailingHeader
    @ViewBuilder var content: () -> Content

    @Environment(\.ozTheme) private var theme

    init(
        style: OzTVModalPresentationStyle,
        title: String,
        subtitle: String? = nil,
        onClose: (() -> Void)? = nil,
        @ViewBuilder trailingHeader: @escaping () -> TrailingHeader,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.style = style
        self.title = title
        self.subtitle = subtitle
        self.onClose = onClose
        self.trailingHeader = trailingHeader
        self.content = content
    }

    init(
        style: OzTVModalPresentationStyle,
        title: String,
        subtitle: String? = nil,
        onClose: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) where TrailingHeader == EmptyView {
        self.init(
            style: style,
            title: title,
            subtitle: subtitle,
            onClose: onClose,
            trailingHeader: { EmptyView() },
            content: content
        )
    }

    private var surfaceFill: Color { Color(red: 0.055, green: 0.072, blue: 0.115) }
    private var canvasFill: Color { Color(red: 0.035, green: 0.045, blue: 0.075) }

    var body: some View {
        Group {
            switch style {
            case .fullScreen:
                ZStack {
                    canvasFill.ignoresSafeArea()
                    VStack(alignment: .leading, spacing: 18) {
                        headerBar(titleSize: 34, subtitleSize: 21)
                            .padding(.horizontal, 54)
                            .padding(.top, 34)
                            .focusSection()

                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 1)
                            .padding(.horizontal, 54)

                        content()
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .focusSection()
                    }
                }

            case .inspector(let width):
                ZStack(alignment: .trailing) {
                    Color.black.opacity(0.56)
                        .ignoresSafeArea()

                    VStack(alignment: .leading, spacing: 14) {
                        headerBar(titleSize: 30, subtitleSize: 20)
                            .focusSection()

                        Rectangle()
                            .fill(Color.white.opacity(0.10))
                            .frame(height: 1)

                        content()
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .focusSection()
                    }
                    .padding(26)
                    .frame(width: width)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(surfaceFill.opacity(0.96))
                            .overlay(
                                RoundedRectangle(cornerRadius: 26, style: .continuous)
                                    .stroke(Color.white.opacity(0.13), lineWidth: 1.2)
                            )
                    )
                    .shadow(color: .black.opacity(0.55), radius: 28, x: -8, y: 0)
                    .padding(.vertical, 28)
                    .padding(.trailing, 32)
                }
                .presentationBackground(.clear)

            case .dialog(let width):
                ZStack {
                    Color.black.opacity(0.70)
                        .ignoresSafeArea()

                    VStack(alignment: .leading, spacing: 18) {
                        headerBar(titleSize: 31, subtitleSize: 20)
                            .focusSection()

                        Rectangle()
                            .fill(Color.white.opacity(0.10))
                            .frame(height: 1)

                        content()
                    }
                    .padding(30)
                    .frame(width: width, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(surfaceFill.opacity(0.97))
                            .overlay(
                                RoundedRectangle(cornerRadius: 26, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1.2)
                            )
                    )
                    .shadow(color: .black.opacity(0.60), radius: 32, y: 12)
                }
                .presentationBackground(.clear)
            }
        }
        .onExitCommand {
            onClose?()
        }
    }

    @ViewBuilder
    private func headerBar(titleSize: CGFloat, subtitleSize: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: titleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: subtitleSize, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            trailingHeader()
            if let onClose {
                OzTVCloseIconButton(action: onClose)
            }
        }
    }
}
#endif

enum TVSidebarDestination: String, CaseIterable, Identifiable, Hashable {
    case search
    case home
    case discover
    case liveTV
    case movies
    case series
    case myStuff
    case playSomething
    case profiles
    case providers
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Search"
        case .home: return "Home"
        case .discover: return "Discover"
        case .liveTV: return "Live TV"
        case .movies: return "Movies"
        case .series: return "Series"
        case .myStuff: return "My Stuff"
        case .playSomething: return "Play Something"
        case .profiles: return "Profiles"
        case .providers: return "Providers"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .search: return "magnifyingglass"
        case .home: return "house.fill"
        case .discover: return "sparkles"
        case .liveTV: return "dot.radiowaves.left.and.right"
        case .movies: return "film.fill"
        case .series: return "tv.fill"
        case .myStuff: return "bookmark.fill"
        case .playSomething: return "shuffle.circle.fill"
        case .profiles: return "person.crop.circle.fill"
        case .providers: return "server.rack"
        case .settings: return "gearshape.fill"
        }
    }
}

/// OzOTV 3.0: Apple TV+ / Netflix 2026 Floating Liquid-Glass Top Navigation Pill (replaces left rail).
struct TVFloatingGlassNavBar: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let activeDestination: TVSidebarDestination
    let activeProfileName: String
    let activeProviderName: String?
    let hasProviderSwitchResult: Bool
    let isKidsProfile: Bool
    let badgeCountMyStuff: Int
    var showDiscover: Bool = false
    var focusTrigger: Int = 0
    var defaultFocusEnabled: Bool = true
    let onSelect: (TVSidebarDestination) -> Void
    var onMoveDown: (() -> Void)? = nil

    @FocusState private var focusedItem: TVSidebarDestination?
    @State private var focusRetryTask: Task<Void, Never>?
    @Namespace private var navFocusScope

    private var mainTabs: [TVSidebarDestination] {
        showDiscover
            ? [.search, .home, .liveTV, .movies, .series, .discover, .myStuff]
            : [.search, .home, .liveTV, .movies, .series, .myStuff]
    }

    private var sectionTabs: Set<TVSidebarDestination> {
        showDiscover
            ? [.home, .liveTV, .movies, .series, .discover, .myStuff]
            : [.home, .liveTV, .movies, .series, .myStuff]
    }

    var body: some View {
        let barHasFocus = focusedItem != nil
        let tabFontSize: CGFloat = 28
        let tabIconSize: CGFloat = 26
        let tabHPad: CGFloat = 24
        let searchHPad: CGFloat = 20

        HStack(spacing: 16) {
            // Frameless sleek brand mark (saves width in Arabic / German / French)
            HStack(spacing: 10) {
                Image(systemName: "sparkles.tv.fill")
                    .font(.system(size: 29, weight: .bold))
                    .foregroundStyle(theme.accent)
                Text("OzOTV")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.65), radius: 8, y: 2)

            Spacer(minLength: 10)

            // Center Floating Glass Pill (TV-scale typography & touch targets)
            HStack(spacing: 10) {
                ForEach(mainTabs) { item in
                    let isSelected = activeDestination == item
                    let isFocused = focusedItem == item
                    Button {
                        let staysInBar = item != .search && item != .playSomething && item != .profiles && item != .settings
                        onSelect(item)
                        if staysInBar {
                            focusedItem = item
                            DispatchQueue.main.async {
                                focusedItem = item
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if item == .search || item == .playSomething {
                                Image(systemName: item == .playSomething ? "dice.fill" : item.icon)
                                    .font(.system(size: tabIconSize, weight: .bold))
                            }
                            if item != .search {
                                Text(item == .playSomething ? L10n.t("Tonight", language: lang) : L10n.t(item.title, language: lang))
                                    .font(.system(size: tabFontSize, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.84)
                            }
                            if item == .myStuff && badgeCountMyStuff > 0 {
                                Text("\(badgeCountMyStuff)")
                                    .font(.system(size: 18, weight: .heavy).monospacedDigit())
                                    .foregroundStyle(isFocused ? .white : .black)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background((isFocused ? Color.black.opacity(0.76) : theme.accent), in: Capsule())
                            }
                        }
                        .foregroundStyle(
                            isFocused ? .black : (isSelected ? theme.accent : .white.opacity(0.90))
                        )
                        .padding(.horizontal, item == .search ? searchHPad : tabHPad)
                        .padding(.vertical, 13)
                        .background(
                            Capsule()
                                .fill(
                                    isFocused
                                        ? Color.white
                                        : (isSelected ? theme.accent.opacity(0.20) : Color.clear)
                                )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected && !isFocused ? theme.accent.opacity(0.52) : Color.clear, lineWidth: 1.6)
                        )
                        .animation(.easeOut(duration: 0.12), value: isFocused)
                    }
                    .buttonStyle(OzPillButtonStyle(drawsFocusRing: false))
                    .focused($focusedItem, equals: item)
                    .prefersDefaultFocus(isSelected, in: navFocusScope)
                    .accessibilityIdentifier("nav.tab.\(item.rawValue)")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(Color(red: 0.05, green: 0.07, blue: 0.12).opacity(barHasFocus ? 0.94 : 0.78))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(barHasFocus ? 0.22 : 0.13), lineWidth: 1.2)
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 18, y: 7)
            .layoutPriority(activeProviderName == nil ? 0 : 1)

            Spacer(minLength: 10)

            // The Home viewing context groups two direct destinations without adding a menu.
            HStack(spacing: 12) {
                viewingContext

                let settingsFocused = focusedItem == .settings
                let settingsSelected = activeDestination == .settings
                Button {
                    onSelect(.settings)
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(settingsFocused ? .black : (settingsSelected ? theme.accent : .white.opacity(0.90)))
                        .frame(width: 56, height: 56)
                        .background(
                            Circle()
                                .fill(settingsFocused ? Color.white : Color.black.opacity(0.54))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1.2)
                        )
                        .animation(.easeOut(duration: 0.12), value: settingsFocused)
                }
                .buttonStyle(OzPillButtonStyle(drawsFocusRing: false))
                .focused($focusedItem, equals: .settings)
                .accessibilityLabel(L10n.t("Settings", language: lang))
                .accessibilityIdentifier("nav.tab.settings")
            }
        }
        .opacity(barHasFocus ? 1.0 : 0.78)
        .animation(.easeOut(duration: 0.18), value: barHasFocus)
        .padding(.horizontal, 44)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .zIndex(30)
        .focusScope(navFocusScope)
        .focusSection()
        .defaultFocus($focusedItem, defaultFocusEnabled ? activeDestination : nil, priority: .userInitiated)
        .onAppear {
            if defaultFocusEnabled {
                claimFocus(target: activeDestination)
            }
        }
        .onDisappear {
            focusRetryTask?.cancel()
        }
        .onChange(of: focusTrigger) { _, _ in
            claimFocus(target: activeDestination)
        }
        .onChange(of: focusedItem) { oldValue, newValue in
            if oldValue != nil, newValue != nil, oldValue != newValue {
                focusRetryTask?.cancel()
            }
            // Whenever focus enters the top nav bar from page content below, land on the active page's tab without switching sections.
            if oldValue == nil, let newValue, newValue != activeDestination {
                let isInBar = mainTabs.contains(activeDestination)
                    || activeDestination == .profiles
                    || activeDestination == .settings
                if isInBar {
                    focusedItem = activeDestination
                    DispatchQueue.main.async {
                        if focusedItem == newValue {
                            focusedItem = activeDestination
                        }
                    }
                }
            }
        }
        .onMoveCommand { direction in
            if direction == .down {
                focusRetryTask?.cancel()
                if let target = focusedItem, sectionTabs.contains(target), target != activeDestination {
                    onSelect(target)
                    focusedItem = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(60))
                        onMoveDown?()
                    }
                } else {
                    focusedItem = nil
                    onMoveDown?()
                }
            }
        }
    }

    private func claimFocus(target: TVSidebarDestination) {
        focusRetryTask?.cancel()
        focusedItem = target
        focusRetryTask = Task { @MainActor in
            for delayMs in [80, 180, 220, 260] {
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled, defaultFocusEnabled else { return }
                if focusedItem != target {
                    focusedItem = target
                }
            }
        }
    }

    @ViewBuilder
    private var viewingContext: some View {
        if let activeProviderName {
            HStack(spacing: 4) {
                viewingButton(.profiles, name: activeProfileName, role: "Profile")
                Rectangle()
                    .fill(.white.opacity(0.20))
                    .frame(width: 1, height: 28)
                    .accessibilityHidden(true)
                viewingButton(.providers, name: activeProviderName, role: "Provider")
            }
            .padding(4)
            .background(.black.opacity(0.54), in: Capsule())
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1.2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        } else {
            viewingButton(.profiles, name: activeProfileName)
        }
    }

    private func viewingButton(_ destination: TVSidebarDestination, name: String, role: String? = nil) -> some View {
        let isFocused = focusedItem == destination
        let kids = destination == .profiles && isKidsProfile
        let grouped = role != nil
        return Button {
            onSelect(destination)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: kids ? "figure.and.child.holdinghands" : destination.icon)
                    .font(.system(size: grouped ? 21 : 25, weight: .bold))
                    .foregroundStyle(isFocused ? .black : (kids ? .orange : theme.accent))
                VStack(alignment: .leading, spacing: 1) {
                    if let role {
                        Text(L10n.t(role, language: lang))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isFocused ? Color.black.opacity(0.75) : .white.opacity(0.74))
                    }
                    Text(name)
                        .font(.system(size: grouped ? 22 : 25, weight: .bold, design: .rounded))
                        .foregroundStyle(isFocused ? .black : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(grouped ? 0.88 : 1)
                }
                if destination == .providers && hasProviderSwitchResult {
                    Image(systemName: "info.circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isFocused ? .black : theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, grouped ? 12 : 20)
            .padding(.vertical, grouped ? 7 : 13)
            .background(isFocused ? Color.white : (grouped ? .clear : .black.opacity(0.54)), in: Capsule())
            .overlay {
                Capsule().strokeBorder(kids ? Color.orange.opacity(0.55) : (grouped ? .clear : .white.opacity(0.16)), lineWidth: 1.2)
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.12), value: isFocused)
        }
        .buttonStyle(OzPillButtonStyle(drawsFocusRing: false))
        .focused($focusedItem, equals: destination)
        .accessibilityLabel(L10n.format(destination == .providers ? "Provider: {1}" : "Profile: {1}", name, language: lang))
        .accessibilityHint(destination == .providers && hasProviderSwitchResult ? L10n.t("Review provider switch details", language: lang) : "")
        .accessibilityIdentifier("nav.tab.\(destination.rawValue)")
    }
}

struct FocusedStageItem: Equatable {
    let section: LibrarySection
    let item: StreamItem
    let subtitle: String?
    let sourceCount: Int
    let hasNewEpisode: Bool
    let progress: Double?
}

/// OzOTV 3.0 Edge-to-Edge Cinema Stage with Rich Details Mode (poster + plot + cast + country + "Ends At" clock).
struct TVLivingFocusStage: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let focused: FocusedStageItem?
    let store: IPTVStore
    let credentials: ProviderCredentials
    var tasteProfile: TasteProfile = .default
    var compact: Bool = false
    var richDetailsMode: Bool = false
    var showMatchBadge: Bool = false
    @Binding var ambientColor: Color

    @State private var details: MediaInfoDetails?
    @State private var detailTask: Task<Void, Never>?

    private func cleanRatingText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let stripped = raw
            .replacingOccurrences(of: "★", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let focused {
                GeometryReader { geo in
                    OzResilientImage(
                        urls: [details?.backdropURL, focused.item.backdrop, focused.item.artwork, details?.artwork],
                        contentMode: .fill,
                        maxPixelSize: 1280
                    ) {
                        LinearGradient(
                            colors: [ambientColor.opacity(0.60), Color(red: 0.04, green: 0.05, blue: 0.09)],
                            startPoint: .topTrailing,
                            endPoint: .bottomLeading
                        )
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
                .overlay(
                    LinearGradient(
                        colors: [
                            Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.95),
                            Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.68),
                            Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.22)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay(
                    LinearGradient(
                        colors: [.clear, Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.45), Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                let matchPct = showMatchBadge && focused.section != .live
                    ? OzMatchAndClockEngine.matchPercentage(
                        for: focused.item,
                        section: focused.section,
                        categoryName: store.categoryName(for: focused.item, in: focused.section),
                        mediaInfo: details,
                        tasteProfile: tasteProfile
                    )
                    : nil
                let runtimeMins = OzMatchAndClockEngine.parseRuntimeMinutes(from: details?.duration)
                let endsAt = focused.section == .live ? nil : OzMatchAndClockEngine.endsAtClockString(
                    runtimeMinutes: runtimeMins,
                    progressFraction: focused.progress
                )
                let cleanedRating = cleanRatingText(details?.rating ?? TopShelfEntry.formatRating(focused.item.rating))
                let genreLabel = details?.genre?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? focused.item.genreText?.trimmingCharacters(in: .whitespacesAndNewlines)
                let countryLabel = details?.country?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? focused.item.country?.trimmingCharacters(in: .whitespacesAndNewlines)

                HStack(alignment: .center, spacing: 22) {
                    if richDetailsMode {
                        OzResilientImage(
                            urls: [focused.item.artwork, details?.artwork, focused.item.backdrop],
                            contentMode: .fill,
                            fallbackTitle: focused.item.name,
                            allowIMDbRescue: focused.section != .live
                        ) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                                .overlay(
                                    Image(systemName: focused.section.icon)
                                        .font(.system(size: 32, weight: .light))
                                        .foregroundStyle(.white.opacity(0.65))
                                )
                        }
                        .frame(width: 102, height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                    }

                    VStack(alignment: .leading, spacing: richDetailsMode ? 6 : 10) {
                        HStack(spacing: 10) {
                            Text(focused.section.localizedName(in: lang).uppercased())
                                .font(.system(size: 18, weight: .heavy, design: .rounded))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4)
                                .background(theme.accent, in: Capsule())

                            if let matchPct {
                                Text("\(matchPct)% \(L10n.t("Match", language: lang))")
                                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                                    .foregroundStyle(Color(red: 0.24, green: 0.94, blue: 0.56))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.52), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color(red: 0.24, green: 0.94, blue: 0.56).opacity(0.45), lineWidth: 1))
                            }

                            if focused.hasNewEpisode {
                                Text(L10n.t("NEW EPISODE", language: lang))
                                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 4)
                                    .background(Color.green, in: Capsule())
                            }

                            if let year = details?.releaseYear
                                ?? focused.item.releaseYear.map(String.init)
                                ?? TopShelfEntry.inferReleaseYear(from: focused.item.name).map(String.init) {
                                Text(year)
                                    .font(.system(size: 23, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                            }

                            if let rating = cleanedRating {
                                Text("★ \(rating)")
                                    .font(.system(size: 23, weight: .bold))
                                    .foregroundStyle(.yellow)
                            }

                            if let ageCert = details?.parentsGuide?.ageRating, !ageCert.isEmpty {
                                Text(ageCert)
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.45), lineWidth: 1))
                            }

                            if let dur = details?.duration, !dur.isEmpty {
                                Text(dur)
                                    .font(.system(size: 22, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.80))
                            }

                            if richDetailsMode, let countryLabel, !countryLabel.isEmpty {
                                Text(countryLabel)
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(1)
                            }

                            if let endsAt {
                                Label("\(L10n.t("Ends", language: lang)) \(endsAt)", systemImage: "clock")
                                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.13), in: Capsule())
                            }

                            ForEach(TopShelfEntry.inferQualityTags(from: focused.item.name).prefix(2), id: \.self) { tag in
                                Text(tag)
                                    .font(.system(size: 18, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(.white.opacity(0.18), in: Capsule())
                            }

                            if focused.sourceCount > 1 {
                                Text("\(focused.sourceCount) \(L10n.t("Sources", language: lang))")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(theme.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(theme.accent.opacity(0.18), in: Capsule())
                            }
                        }

                        Text(details?.title ?? TopShelfEntry.cleanDisplayTitle(focused.item.name))
                            .font(.system(size: richDetailsMode ? 36 : 48, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.55), radius: 8, y: 3)

                        if richDetailsMode, let genreLabel, !genreLabel.isEmpty {
                            Text(genreLabel)
                                .font(.system(size: 20, weight: .semibold, design: .rounded))
                                .foregroundStyle(theme.accent.opacity(0.95))
                                .lineLimit(1)
                        }

                        if let plot = details?.plot, !plot.isEmpty {
                            Text(plot)
                                .font(.system(size: richDetailsMode ? 22 : 26, weight: .regular))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(2)
                                .frame(maxWidth: richDetailsMode ? 1140 : 1040, alignment: .leading)
                        } else if let subtitle = focused.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: richDetailsMode ? 22 : 26, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(2)
                        }

                        if !richDetailsMode && !compact {
                            let directorText = details?.director?.trimmingCharacters(in: .whitespacesAndNewlines)
                            let castList = details?.cast?
                                .split(separator: ",")
                                .prefix(4)
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty }
                                .joined(separator: " · ")
                            let creditsLine: String? = {
                                var parts: [String] = []
                                if let directorText, !directorText.isEmpty {
                                    parts.append("\(L10n.t("Director", language: lang)): \(directorText)")
                                }
                                if let castList, !castList.isEmpty {
                                    parts.append(castList)
                                }
                                return parts.isEmpty ? nil : parts.joined(separator: "   •   ")
                            }()
                            if let creditsLine {
                                Text(creditsLine)
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .lineLimit(1)
                            }
                        }

                        if let prog = focused.progress, prog > 0.02, prog < WatchHistoryEntry.completionThreshold {
                            ProgressView(value: prog)
                                .tint(theme.accent)
                                .frame(maxWidth: 440)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, richDetailsMode ? 26 : 54)
                .padding(.vertical, richDetailsMode ? 16 : 0)
                .padding(.bottom, richDetailsMode ? 0 : (compact ? 14 : 20))
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 18) {
                    Image(systemName: "sparkles.tv.fill")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(theme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("OzOTV")
                            .font(.system(size: 44, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                        Text(L10n.t("Select a category or title to inspect details and start watching.", language: lang))
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .padding(.horizontal, richDetailsMode ? 26 : 54)
                .padding(.bottom, richDetailsMode ? 16 : 22)
                .frame(maxWidth: .infinity, alignment: .bottomLeading)
            }
        }
        .frame(height: richDetailsMode ? 200 : (compact ? 280 : 365))
        .clipShape(RoundedRectangle(cornerRadius: richDetailsMode ? 20 : 0, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: richDetailsMode ? 20 : 0, style: .continuous)
                .strokeBorder(richDetailsMode ? Color.white.opacity(0.10) : Color.clear, lineWidth: 1)
        )
        .padding(.horizontal, richDetailsMode ? 54 : 0)
        .padding(.bottom, richDetailsMode ? 10 : 0)
        .animation(.easeInOut(duration: 0.22), value: compact)
        .onChange(of: focused.map { "\($0.section.id)-\($0.item.id)" }) { _, _ in
            loadDetailsAndColor(for: focused)
        }
        .onAppear {
            loadDetailsAndColor(for: focused)
        }
    }

    private func loadDetailsAndColor(for target: FocusedStageItem?) {
        detailTask?.cancel()
        guard let target else {
            details = nil
            return
        }
        let cacheKey = "\(target.section.id)-\(target.item.id)"
        details = store.mediaInfoCache[cacheKey]
        let artURL = target.item.backdrop ?? target.item.artwork

        detailTask = Task {
            // Debounce fast remote scrolling so we never spam metadata fetches
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }

            if let extracted = await AmbientColorCache.shared.warmColor(for: artURL) {
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        ambientColor = extracted
                    }
                }
            }

            if target.section != .live && details == nil {
                let fetched = await store.fetchMediaInfo(
                    item: target.item,
                    section: target.section,
                    seriesDetails: nil,
                    server: credentials.server,
                    username: credentials.username,
                    password: credentials.password
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        details = fetched
                    }
                }
            }
        }
    }
}

/// OzOTV 3.0 Apple TV+ Widescreen 16:9 "Up Next" Card (`384×216`) with episode tag, time left & Ends-At clock.
struct TVWideUpNextCard: View {
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    let entry: WatchHistoryEntry
    let isFavourite: Bool

    var body: some View {
        let progress = min(max(entry.progress ?? 0.06, 0.03), 0.98)
        let endsAt = OzMatchAndClockEngine.endsAtClockString(
            remainingSeconds: entry.durationSeconds > 120 ? entry.durationSeconds * (1.0 - progress) : nil
        )

        ZStack(alignment: .bottomLeading) {
            OzResilientImage(
                urls: [entry.episode?.artwork, entry.item.backdrop, entry.item.artwork],
                contentMode: .fill,
                fallbackTitle: entry.item.name,
                allowIMDbRescue: entry.section != .live
            ) {
                LinearGradient(
                    colors: [theme.primaryIdle, Color(red: 0.05, green: 0.07, blue: 0.13)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .frame(width: 410, height: 230)
            .clipped()

            LinearGradient(
                colors: [.black.opacity(0.08), .black.opacity(0.45), .black.opacity(0.92)],
                startPoint: .top,
                endPoint: .bottom
            )

            // Top badges
            VStack {
                HStack {
                    Text(entry.section.localizedName(in: lang).uppercased())
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(theme.accent, in: Capsule())
                    Spacer()
                    if isFavourite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(.pink)
                            .padding(7)
                            .background(.black.opacity(0.62), in: Circle())
                    }
                }
                Spacer()
            }
            .padding(14)

            // Bottom title, remaining time & progress bar
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            Text(entry.subtitle)
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)
                            if let endsAt {
                                Text("· \(L10n.t("Ends", language: lang)) \(endsAt)")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.64))
                            }
                        }
                        .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                }

                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.24))
                        Capsule()
                            .fill(theme.accent)
                            .frame(width: max(10, bar.size.width * progress))
                    }
                }
                .frame(height: 5)
            }
            .padding(16)
        }
        .frame(width: 410, height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// OzOTV 3.0 Netflix / Max Sculpted "Top 10" Ranked Poster Card.
struct TVTopTenCard: View {
    @Environment(\.ozTheme) private var theme
    let entry: TopTenEntry
    let isFavourite: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: -20) {
            Text("\(entry.rank)")
                .font(.system(size: 138, weight: .black, design: .rounded))
                .foregroundStyle(
                    LinearGradient(
                        colors: [theme.accent.opacity(0.92), Color.white.opacity(0.18)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: .black.opacity(0.75), radius: 8, x: 2, y: 4)
                .frame(width: entry.rank == 10 ? 132 : 92, alignment: .trailing)
                .padding(.bottom, -10)
                .zIndex(0)

            ZStack(alignment: .topTrailing) {
                OzResilientImage(
                    urls: [entry.item.artwork, entry.item.backdrop],
                    contentMode: .fill,
                    fallbackTitle: entry.item.name,
                    allowIMDbRescue: entry.section != .live
                ) {
                    LinearGradient(
                        colors: [theme.primaryIdle, Color(red: 0.07, green: 0.09, blue: 0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .overlay(
                        Image(systemName: entry.section.icon)
                            .font(.system(size: 46, weight: .light))
                            .foregroundStyle(.white.opacity(0.7))
                    )
                }
                .frame(width: 192, height: 278)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )

                if isFavourite {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.pink)
                        .padding(7)
                        .background(Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.68), in: Circle())
                        .padding(10)
                }
            }
            .zIndex(1)
        }
        .padding(.leading, 6)
        .padding(.vertical, 4)
    }
}

/// OzOTV 3.0 Tonight's Concierge Vibe Bar (shown inside Player HUD during Play Something).
struct TVConciergeVibeBar: View {
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    let activeVibe: ConciergeVibe
    let currentReason: String
    let onPickNext: (ConciergeVibe) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                Button {
                    onPickNext(activeVibe)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "dice.fill")
                            .font(.system(size: 23, weight: .bold))
                        Text(L10n.t("Another Pick", language: lang))
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(theme.accent, in: Capsule())
                }
                .buttonStyle(OzPillButtonStyle())

                ForEach(ConciergeVibe.allCases) { vibe in
                    let selected = vibe == activeVibe
                    Button {
                        onPickNext(vibe)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: vibe.icon)
                                .font(.system(size: 21, weight: .bold))
                            Text(L10n.t(vibe.title, language: lang))
                                .font(.system(size: 23, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(selected ? theme.accent : .white.opacity(0.88))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(selected ? theme.accent.opacity(0.20) : Color.black.opacity(0.52))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(selected ? theme.accent : Color.white.opacity(0.18), lineWidth: 1.2)
                        )
                    }
                    .buttonStyle(OzPillButtonStyle())
                }

                if !currentReason.isEmpty {
                    Text(currentReason)
                        .font(.system(size: 21, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.68))
                        .padding(.leading, 8)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
        .scrollClipDisabled()
    }
}

/// Shared Poster Wall split-fade category tile: quiet page-navy leading zone for crisp English/Arabic titles + trailing 3-poster collage.
private struct TVPosterWallCategoryTile: View {
    @Environment(\.ozTheme) private var theme
    let title: String
    let countText: String
    let artworkURLs: [URL]
    let fallbackIcon: String
    let isPinned: Bool
    let isHidden: Bool
    var isLiveLogos: Bool = false
    var height: CGFloat = 172

    private static let pageNavy = Color(red: 0.035, green: 0.045, blue: 0.075)
    private static let cardBase = Color(red: 0.055, green: 0.070, blue: 0.115)

    var body: some View {
        let samples = Array(artworkURLs.prefix(3))
        ZStack(alignment: .leading) {
            Self.cardBase

            // Trailing artwork collage (58% width)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                if !samples.isEmpty {
                    if isLiveLogos {
                        HStack(spacing: 10) {
                            ForEach(Array(samples.enumerated()), id: \.offset) { _, url in
                                OzResilientImage(urls: [url], contentMode: .fit, maxPixelSize: 280) {
                                    Image(systemName: fallbackIcon)
                                        .font(.system(size: 28, weight: .semibold))
                                        .foregroundStyle(theme.accent.opacity(0.75))
                                }
                                .padding(10)
                                .frame(width: 96, height: 74)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .padding(.trailing, 20)
                    } else {
                        HStack(spacing: 3) {
                            ForEach(Array(samples.enumerated()), id: \.offset) { _, url in
                                OzResilientImage(urls: [url], contentMode: .fill, maxPixelSize: 360) {
                                    Self.cardBase
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                            }
                        }
                        .frame(width: 340, height: height + 16)
                        .projectionEffect(ProjectionTransform(CGAffineTransform(a: 1, b: 0, c: -0.08, d: 1, tx: 14, ty: 0)))
                    }
                } else {
                    LinearGradient(
                        colors: [Self.cardBase, (isHidden ? Color.orange : theme.accent).opacity(0.18)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .overlay(alignment: .trailing) {
                        Image(systemName: isHidden ? "eye.slash.fill" : fallbackIcon)
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundStyle((isHidden ? Color.orange : theme.accent).opacity(0.32))
                            .padding(.trailing, 28)
                    }
                }
            }
            .saturation(isHidden ? 0.15 : 1.0)
            .opacity(isHidden ? 0.55 : 1.0)

            // Horizontal page-navy scrim keeping the leading 52% quiet and high-contrast
            LinearGradient(
                stops: [
                    .init(color: Self.pageNavy.opacity(0.98), location: 0.0),
                    .init(color: Self.pageNavy.opacity(0.95), location: 0.48),
                    .init(color: Self.pageNavy.opacity(isLiveLogos ? 0.25 : 0.36), location: 0.76),
                    .init(color: Self.pageNavy.opacity(0.05), location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Leading title + count
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.5), radius: 4, y: 1)

                Text(countText)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(isHidden ? Color.orange : theme.accent.opacity(0.92))
                    .lineLimit(1)
            }
            .padding(.leading, 22)
            .padding(.trailing, 16)
            .frame(maxWidth: 310, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if isPinned || isHidden {
                Image(systemName: isHidden ? "eye.slash.fill" : "pin.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(isHidden ? .orange : .white)
                    .padding(8)
                    .background(Self.pageNavy.opacity(0.76), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .padding(10)
            }
        }
    }
}

/// True 2:3 Clean-Art Focus-Reveal poster card: isolates `@Environment(\.isFocused)` so focus hops redraw only the 2 changing cards.
private struct TVFocusRevealPosterCard: View {
    @Environment(\.isFocused) private var isFocused
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    let item: StreamItem
    let section: LibrarySection
    let cleanTitle: String
    let metaLine: String
    let is4K: Bool
    let isFavourite: Bool
    let progress: Double?
    var isWatched: Bool = false

    private static let pageNavy = Color(red: 0.035, green: 0.045, blue: 0.075)

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            OzResilientImage(
                urls: [item.artwork, item.backdrop],
                contentMode: .fill,
                fallbackTitle: item.name,
                allowIMDbRescue: section != .live
            ) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(
                        colors: [theme.primaryIdle, Self.pageNavy],
                        startPoint: .topTrailing,
                        endPoint: .bottomLeading
                    )
                    Image(systemName: section.icon)
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(.white.opacity(0.35))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text(cleanTitle)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(2)
                        .padding(14)
                }
            }

            LinearGradient(
                stops: isFocused
                    ? [
                        .init(color: .clear, location: 0.36),
                        .init(color: Self.pageNavy.opacity(0.68), location: 0.66),
                        .init(color: Self.pageNavy.opacity(0.96), location: 1.0)
                    ]
                    : [
                        .init(color: .clear, location: 0.72),
                        .init(color: Self.pageNavy.opacity(0.45), location: 1.0)
                    ],
                startPoint: .top,
                endPoint: .bottom
            )
            .animation(.easeOut(duration: 0.16), value: isFocused)

            if isFocused {
                VStack(alignment: .leading, spacing: 3) {
                    Text(cleanTitle)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.6), radius: 4, y: 1)

                    if !metaLine.isEmpty {
                        Text(metaLine)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, progress != nil ? 14 : 12)
                .transition(.opacity)
            }

            if let progress, progress > 0.02, progress < WatchHistoryEntry.completionThreshold {
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.18))
                        Rectangle().fill(theme.accent).frame(width: max(8, bar.size.width * progress))
                    }
                }
                .frame(height: 4)
            }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            let showWatched = section != .live && (isWatched || (progress ?? 0) >= WatchHistoryEntry.completionThreshold)
            if showWatched {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text(L10n.t("Watched", language: lang))
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.92), in: Capsule())
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
            } else if is4K {
                Text("4K")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Self.pageNavy.opacity(0.72), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .padding(10)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isFavourite {
                Image(systemName: "heart.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.pink)
                    .padding(7)
                    .background(Self.pageNavy.opacity(0.68), in: Circle())
                    .padding(10)
            }
        }
    }
}

/// OzOTV Movies & Series Provider Categories browser with Rich Top Details Stage and persistent focus memory.
struct TVMediaStorefrontView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let section: LibrarySection
    let store: IPTVStore
    let userStore: UserLibraryStore
    let downloadManager: DownloadManager
    let credentials: ProviderCredentials
    let appSettings: AppSettings
    @Binding var ambientColor: Color
    @Binding var selectedFolderID: String?
    @Binding var showHiddenCategories: Bool
    @Binding var lastFocusedFolderID: String?
    @Binding var lastFocusedItemID: String?
    var focusTrigger: Int = 0
    var autoFocusOnAppear: Bool = true
    var onContentFocused: (() -> Void)? = nil
    let onUnlockHiddenCategories: () -> Void
    let onSelectItem: (LibrarySection, StreamItem, [StreamItem]) -> Void
    let onToggleFavourite: (StreamItem, LibrarySection) -> Void
    var onMarkAlreadyWatched: ((StreamItem, LibrarySection) -> Void)? = nil
    var onDismissRecommendation: ((StreamItem, LibrarySection) -> Void)? = nil

    @State private var folderSortOrder: CategorySortOrder = .provider
    @State private var focusedStage: FocusedStageItem?
    @State private var stageDebounceTask: Task<Void, Never>?
    @State private var enteredFolderFromCategories = false
    @State private var returnedToCategoriesFromFolder = false
    @State private var focusRestoreTask: Task<Void, Never>?
    @State private var restoringFolderTargetID: String?
    @FocusState private var focusedCardKey: String?
    @FocusState private var focusedFolderID: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private func tf(_ key: String, _ args: String...) -> String {
        var text = t(key)
        for (idx, arg) in args.enumerated() {
            text = text.replacingOccurrences(of: "{\(idx + 1)}", with: arg)
        }
        return text
    }

    private var visibleCategories: [ProviderCategory] {
        OzStorefrontEngine.visibleCategories(
            for: section,
            from: store.categories[section] ?? [],
            pinnedCategoryKeys: userStore.pinnedCategoryKeys,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            includeHidden: showHiddenCategories,
            kidsMode: userStore.activeProfile.isKids
        )
    }

    private func makeStageItem(for item: StreamItem, subtitle: String? = nil) -> FocusedStageItem {
        FocusedStageItem(
            section: section,
            item: item,
            subtitle: subtitle ?? store.categoryName(for: item, in: section),
            sourceCount: store.cachedVariantCount(for: item, in: section),
            hasNewEpisode: userStore.newEpisodeAlert(for: item.id) != nil,
            progress: userStore.historyEntry(for: item.id, in: section)?.progress
        )
    }

    private func leadItem(forCategoryID catID: String) -> StreamItem? {
        let raw = store.items(in: section, categoryID: catID)
        return store.filteredUnwatched(Array(raw.prefix(24)), in: section, tasteProfile: userStore.tasteProfile).first
            ?? raw.first
    }

    private func makeDefaultStage(folderItems: [StreamItem]) -> FocusedStageItem? {
        if selectedFolderID != nil {
            if let saved = lastFocusedItemID, let match = folderItems.first(where: { $0.id == saved }) {
                return makeStageItem(for: match)
            }
            if let first = folderItems.first {
                return makeStageItem(for: first)
            }
        } else {
            let targetCatID = lastFocusedFolderID ?? visibleCategories.first?.id
            if let targetCatID, let lead = leadItem(forCategoryID: targetCatID) {
                let catName = visibleCategories.first(where: { $0.id == targetCatID })?.name
                return makeStageItem(for: lead, subtitle: catName)
            }
        }
        if let fallback = (store.items[section] ?? []).first {
            return makeStageItem(for: fallback)
        }
        return nil
    }

    var body: some View {
        let folderItems: [StreamItem] = {
            guard let folderID = selectedFolderID else { return [] }
            return store.storefrontFolderItems(section: section, categoryID: folderID, order: folderSortOrder, tasteProfile: userStore.tasteProfile)
        }()

        VStack(spacing: 0) {
            if selectedFolderID != nil {
                TVLivingFocusStage(
                    focused: focusedStage ?? makeDefaultStage(folderItems: folderItems),
                    store: store,
                    credentials: credentials,
                    tasteProfile: userStore.tasteProfile,
                    compact: false,
                    richDetailsMode: true,
                    showMatchBadge: appSettings.showSmartRecommendations,
                    ambientColor: $ambientColor
                )
            }

            inlineCategoriesBrowsePane(folderItems: folderItems)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            folderSortOrder = appSettings.defaultSortAlphabetically ? .alphabetical : .provider
        }
        .onChange(of: selectedFolderID) { _, newFolder in
            if newFolder == nil {
                focusedCardKey = nil
                if let targetCat = lastFocusedFolderID, let lead = leadItem(forCategoryID: targetCat) {
                    let catName = visibleCategories.first(where: { $0.id == targetCat })?.name
                    focusedStage = makeStageItem(for: lead, subtitle: catName)
                } else {
                    focusedStage = nil
                }
            } else {
                focusedStage = nil
            }
        }
        .onChange(of: focusedCardKey) { _, newKey in
            guard let newKey else { return }
            onContentFocused?()
            let rawID = newKey.split(separator: "-", maxSplits: 1).last.map(String.init) ?? newKey
            lastFocusedItemID = rawID
            stageDebounceTask?.cancel()
            stageDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled else { return }
                if let item = store.item(withID: rawID, in: section) {
                    focusedStage = makeStageItem(for: item)
                }
            }
        }
        .onChange(of: focusedFolderID) { _, newFolderID in
            guard let newFolderID else { return }
            if let pending = restoringFolderTargetID {
                if newFolderID == pending {
                    restoringFolderTargetID = nil
                    focusRestoreTask?.cancel()
                } else {
                    // Ignore transient UIKit row-0 focus while ScrollViewReader is still scrolling to `pending`.
                    return
                }
            }
            onContentFocused?()
            lastFocusedFolderID = newFolderID
            stageDebounceTask?.cancel()
            stageDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                if let lead = leadItem(forCategoryID: newFolderID) {
                    let catName = visibleCategories.first(where: { $0.id == newFolderID })?.name
                    focusedStage = makeStageItem(for: lead, subtitle: catName)
                }
            }
        }
        .onChange(of: selectedFolderID) { oldFolder, newFolder in
            if oldFolder != nil && newFolder == nil {
                returnedToCategoriesFromFolder = true
            } else if oldFolder == nil && newFolder != nil {
                enteredFolderFromCategories = true
            }
        }
        .onDisappear {
            focusRestoreTask?.cancel()
        }
    }

    @ViewBuilder
    private func inlineCategoriesBrowsePane(folderItems: [StreamItem]) -> some View {
        if let folderID = selectedFolderID {
            let folderName = (store.categories[section] ?? []).first(where: { $0.id == folderID })?.name ?? t("Categories")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Button {
                        returnedToCategoriesFromFolder = true
                        selectedFolderID = nil
                    } label: {
                        Label(t("Categories"), systemImage: "chevron.left")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())

                    Text(folderName)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(tf("{1} titles", folderItems.count.formatted()))
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(theme.accent.opacity(0.15), in: Capsule())

                    Spacer()

                    Button {
                        folderSortOrder = folderSortOrder.next()
                    } label: {
                        Label(t(folderSortOrder.rawValue), systemImage: folderSortOrder.icon)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())
                }
                .padding(.horizontal, 54)
                .padding(.top, 10)
                .focusSection()

                if folderItems.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: section.icon)
                            .font(.system(size: 42))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(t("This category is empty"))
                            .font(.system(size: 28, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    let cols = 7
                    let rowCount = (folderItems.count + cols - 1) / cols
                    let targetID = lastFocusedItemID.flatMap { saved in
                        folderItems.contains(where: { $0.id == saved }) ? saved : nil
                    } ?? folderItems.first?.id
                    let targetRow = targetID.flatMap { id in folderItems.firstIndex(where: { $0.id == id }) }.map { $0 / cols } ?? 0
                    let shouldFocus = enteredFolderFromCategories || autoFocusOnAppear
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 26) {
                                ForEach(0..<rowCount, id: \.self) { rowIdx in
                                    let start = rowIdx * cols
                                    let end = min(start + cols, folderItems.count)
                                    HStack(spacing: 22) {
                                        ForEach(start..<end, id: \.self) { idx in
                                            let item = folderItems[idx]
                                            storefrontPosterButton(item: item, queue: folderItems, focusKey: "cat-\(item.id)")
                                                .frame(maxWidth: .infinity)
                                        }
                                        if end - start < cols {
                                            ForEach(0..<(cols - (end - start)), id: \.self) { _ in
                                                Color.clear.frame(maxWidth: .infinity)
                                            }
                                        }
                                    }
                                    .id(rowIdx)
                                }
                            }
                            .padding(.horizontal, 54)
                            .padding(.vertical, 24)
                        }
                        .defaultFocus($focusedCardKey, shouldFocus ? targetID.map { "cat-\($0)" } : nil, priority: .userInitiated)
                        .onAppear {
                            enteredFolderFromCategories = false
                            guard let targetID else { return }
                            let targetKey = "cat-\(targetID)"
                            focusRestoreTask?.cancel()
                            focusRestoreTask = Task { @MainActor in
                                if targetRow > 0 {
                                    proxy.scrollTo(targetRow, anchor: .center)
                                    try? await Task.sleep(for: .milliseconds(60))
                                    guard !Task.isCancelled else { return }
                                    proxy.scrollTo(targetRow, anchor: .center)
                                    try? await Task.sleep(for: .milliseconds(60))
                                    guard !Task.isCancelled else { return }
                                }
                                if shouldFocus {
                                    focusedCardKey = targetKey
                                    try? await Task.sleep(for: .milliseconds(120))
                                    guard !Task.isCancelled else { return }
                                    if focusedCardKey != targetKey {
                                        if targetRow > 0 {
                                            proxy.scrollTo(targetRow, anchor: .center)
                                            try? await Task.sleep(for: .milliseconds(80))
                                            guard !Task.isCancelled else { return }
                                        }
                                        focusedCardKey = targetKey
                                    }
                                }
                            }
                        }
                        .onChange(of: focusTrigger) { _, _ in
                            guard let targetID else { return }
                            let targetKey = "cat-\(targetID)"
                            focusRestoreTask?.cancel()
                            focusRestoreTask = Task { @MainActor in
                                if targetRow > 0 {
                                    proxy.scrollTo(targetRow, anchor: .center)
                                    try? await Task.sleep(for: .milliseconds(60))
                                    guard !Task.isCancelled else { return }
                                }
                                focusedCardKey = targetKey
                                try? await Task.sleep(for: .milliseconds(120))
                                guard !Task.isCancelled else { return }
                                if focusedCardKey != targetKey {
                                    focusedCardKey = targetKey
                                }
                            }
                        }
                    }
                    .focusSection()
                }
            }
        } else {
            storefrontCategoriesGridView()
        }
    }

    private func storefrontCategoriesGridView() -> some View {
        let allCats = store.categories[section] ?? []
        let hiddenCount = allCats.filter { userStore.isCategoryHidden($0.id, in: section) }.count
        let categories = visibleCategories
        let previews = store.categoryPreviews[section] ?? [:]
        let cols = 3
        let rowCount = (categories.count + cols - 1) / cols
        let target = lastFocusedFolderID.flatMap { saved in
            categories.contains(where: { $0.id == saved }) ? saved : nil
        } ?? categories.first?.id
        let targetRow = target.flatMap { id in categories.firstIndex(where: { $0.id == id }) }.map { $0 / cols } ?? 0
        let shouldFocus = returnedToCategoriesFromFolder || autoFocusOnAppear

        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        Text(t("Categories"))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(tf("{1} categories", categories.count.formatted()))
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(theme.accent.opacity(0.15), in: Capsule())
                        Spacer()
                        if !userStore.activeProfile.isKids && (hiddenCount > 0 || showHiddenCategories) {
                            Button {
                                if showHiddenCategories {
                                    showHiddenCategories = false
                                } else if appSettings.hasParentalPIN {
                                    onUnlockHiddenCategories()
                                } else {
                                    showHiddenCategories = true
                                }
                            } label: {
                                Label(
                                    showHiddenCategories ? t("Hide Hidden") : tf("Hidden ({1})", "\(hiddenCount)"),
                                    systemImage: showHiddenCategories ? "eye.slash" : "eye"
                                )
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.11), in: Capsule())
                            }
                            .buttonStyle(OzPillButtonStyle())
                        }
                    }
                    .padding(.horizontal, 54)
                    .padding(.top, 10)

                    LazyVStack(spacing: 20) {
                        ForEach(0..<rowCount, id: \.self) { rowIdx in
                            let start = rowIdx * cols
                            let end = min(start + cols, categories.count)
                            HStack(spacing: 22) {
                                ForEach(start..<end, id: \.self) { idx in
                                    let category = categories[idx]
                                    let preview = previews[category.id]
                                    let count = preview?.itemCount ?? 0
                                    let isPinned = userStore.isPinnedCategory(category.id, in: section)
                                    let isHidden = userStore.isCategoryHidden(category.id, in: section)
                                    Button {
                                        lastFocusedFolderID = category.id
                                        enteredFolderFromCategories = true
                                        selectedFolderID = category.id
                                    } label: {
                                        TVPosterWallCategoryTile(
                                            title: category.name,
                                            countText: isHidden ? tf("Hidden · {1} titles", count.formatted()) : tf("{1} titles", count.formatted()),
                                            artworkURLs: preview?.artworkURLs ?? [],
                                            fallbackIcon: section.icon,
                                            isPinned: isPinned,
                                            isHidden: isHidden,
                                            height: 172
                                        )
                                    }
                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.04, fillOnFocus: false, focusBorderColor: theme.accent))
                                    .focused($focusedFolderID, equals: category.id)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityIdentifier("storefront.\(section.id.lowercased()).category.\(category.id)")
                                    .contextMenu {
                                        Button {
                                            userStore.togglePinnedCategory(category.id, in: section)
                                        } label: {
                                            Label(
                                                isPinned ? t("Unpin Category") : t("Pin Category to Top"),
                                                systemImage: isPinned ? "pin.slash" : "pin"
                                            )
                                        }
                                        Button(role: isHidden ? nil : .destructive) {
                                            userStore.toggleCategoryHidden(category.id, in: section)
                                        } label: {
                                            Label(
                                                isHidden ? t("Unhide Category") : t("Hide Category"),
                                                systemImage: isHidden ? "eye" : "eye.slash"
                                            )
                                        }
                                    }
                                }
                                if end - start < cols {
                                    ForEach(0..<(cols - (end - start)), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            .id(rowIdx)
                        }
                    }
                    .padding(.horizontal, 54)
                    .padding(.vertical, 12)
                }
            }
            .defaultFocus($focusedFolderID, (shouldFocus && targetRow == 0) ? target : nil, priority: .userInitiated)
            .onAppear {
                returnedToCategoriesFromFolder = false
                guard let target else { return }
                focusRestoreTask?.cancel()
                restoringFolderTargetID = shouldFocus ? target : nil
                focusRestoreTask = Task { @MainActor in
                    defer {
                        if restoringFolderTargetID == target {
                            restoringFolderTargetID = nil
                        }
                    }
                    if targetRow > 0 {
                        proxy.scrollTo(targetRow, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(targetRow, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
                    }
                    if shouldFocus {
                        focusedFolderID = nil
                        try? await Task.sleep(for: .milliseconds(25))
                        guard !Task.isCancelled else { return }
                        focusedFolderID = target
                        for delayMs in [120, 220] {
                            try? await Task.sleep(for: .milliseconds(delayMs))
                            guard !Task.isCancelled, restoringFolderTargetID == target, focusedFolderID != target else { return }
                            if targetRow > 0 {
                                proxy.scrollTo(targetRow, anchor: .center)
                                try? await Task.sleep(for: .milliseconds(60))
                                guard !Task.isCancelled, restoringFolderTargetID == target, focusedFolderID != target else { return }
                            }
                            focusedFolderID = target
                        }
                    }
                }
            }
            .onChange(of: focusTrigger) { _, _ in
                guard let target else { return }
                focusRestoreTask?.cancel()
                focusRestoreTask = Task { @MainActor in
                    if targetRow > 0 {
                        proxy.scrollTo(targetRow, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(60))
                        guard !Task.isCancelled else { return }
                    }
                    focusedFolderID = target
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    if focusedFolderID != target {
                        focusedFolderID = target
                    }
                }
            }
        }
        .focusSection()
    }

    @ViewBuilder
    private func storefrontPosterButton(item: StreamItem, queue: [StreamItem], focusKey: String) -> some View {
        let fav = userStore.isFavourite(item, in: section)
        let cleanTitle = TopShelfEntry.cleanDisplayTitle(item.name)
        let ratingText = TopShelfEntry.formatRating(item.rating)?
            .replacingOccurrences(of: "/ 10", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let yearText = item.releaseYear.map(String.init) ?? TopShelfEntry.inferReleaseYear(from: item.name).map(String.init)
        let metaLine = [yearText, ratingText].compactMap { $0 }.joined(separator: " · ")
        let is4K = TopShelfEntry.inferQualityTags(from: item.name).contains("4K")
        let historyEntry = userStore.historyEntry(for: item.id, in: section)
        let prog = historyEntry?.progress
        let watched = (historyEntry?.isCompleted == true)
            || (historyEntry?.manuallyMarkedWatched == true)
            || (section == .movies && userStore.tasteProfile.watchedItemIDs.contains("\(section.id)-\(item.id)"))

        Button {
            lastFocusedItemID = item.id
            onSelectItem(section, item, queue)
        } label: {
            TVFocusRevealPosterCard(
                item: item,
                section: section,
                cleanTitle: cleanTitle,
                metaLine: metaLine,
                is4K: is4K,
                isFavourite: fav,
                progress: prog,
                isWatched: watched
            )
        }
        .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
        .focused($focusedCardKey, equals: focusKey)
        .accessibilityIdentifier("storefront.\(section.id.lowercased()).item.\(item.id)")
        .contextMenu {
            Button {
                onToggleFavourite(item, section)
            } label: {
                Label(fav ? t("Remove from My List") : t("Add to My List"), systemImage: fav ? "bookmark.slash" : "bookmark")
            }
            if let onMarkAlreadyWatched {
                Button {
                    onMarkAlreadyWatched(item, section)
                } label: {
                    Label(t("Already Watched"), systemImage: "checkmark.circle")
                }
            }
            if let onDismissRecommendation {
                Button(role: .destructive) {
                    onDismissRecommendation(item, section)
                } label: {
                    Label(t("Not Interested"), systemImage: "eye.slash")
                }
            }
        }
    }
}

private struct DeskLiveVideoSurface: UIViewRepresentable {
    let playerBox: OzVLCPlayerBox

    func makeUIView(context: Context) -> OzVLCAutoLayoutView {
        let view = OzVLCAutoLayoutView()
        view.onVideoSubviewAttachedOrResized = { [weak playerBox, weak view] in
            guard let playerBox else { return }
            OzVLCPlayerConfig.syncVideoOutputGeometry(player: playerBox.player, aspectRatio: "default", drawableView: view)
        }
        playerBox.player.drawable = view
        return view
    }

    func updateUIView(_ uiView: OzVLCAutoLayoutView, context: Context) {
        uiView.onVideoSubviewAttachedOrResized = { [weak playerBox, weak uiView] in
            guard let playerBox else { return }
            OzVLCPlayerConfig.syncVideoOutputGeometry(player: playerBox.player, aspectRatio: "default", drawableView: uiView)
        }
        if playerBox.player.drawable as? UIView !== uiView {
            playerBox.player.drawable = uiView
        }
    }
}

struct TVLiveBroadcastDeskView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let store: IPTVStore
    let userStore: UserLibraryStore
    let hasParentalPIN: Bool
    let liveCachingMs: Int
    let isLowDataActive: Bool
    let isPreviewPaused: Bool
    @Binding var selectedFolderID: String?
    @Binding var showHiddenCategories: Bool
    @Binding var selectedPillID: String
    @Binding var lastFocusedFolderID: String?
    @Binding var lastFocusedChannelID: String?
    var focusTrigger: Int = 0
    var autoFocusOnAppear: Bool = true
    var onContentFocused: (() -> Void)? = nil
    let resolvePlaybackURL: (StreamItem) -> URL?
    let onPlayFullscreen: (StreamItem, [StreamItem]) -> Void
    let onOpenTVGuide: (() -> Void)?
    let onOpenCustomLists: () -> Void
    let onUnlockHiddenCategories: () -> Void
    let onToggleFavourite: (StreamItem) -> Void
    @State private var enteredFolderFromCategories = false
    @State private var returnedToCategoriesFromFolder = false
    @State private var folderFocusRestoreTask: Task<Void, Never>?
    @State private var restoringFolderTargetID: String?
    @FocusState private var focusedFolderID: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private func tf(_ key: String, _ args: String...) -> String {
        var text = t(key)
        for (idx, arg) in args.enumerated() {
            text = text.replacingOccurrences(of: "{\(idx + 1)}", with: arg)
        }
        return text
    }

    private var availableFavourites: [FavouriteEntry] {
        userStore.favouriteLiveChannels.compactMap { entry in
            guard let channel = store.catalogItem(matching: entry.item, in: .live) else { return nil }
            var current = entry
            current.item = channel
            return current
        }
    }

    private var cachedAllowedLive: [StreamItem] {
        store.liveAllowedChannels(
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids
        )
    }

    private func buildPills(allLive: [StreamItem]) -> [LiveDeskPill] {
        LiveBroadcastDeskEngine.buildPills(
            allLive: allLive,
            liveCategories: store.categories[.live] ?? [],
            favourites: availableFavourites,
            customLists: userStore.customChannelLists,
            recentChannelIDs: userStore.lastChannelRecall.recentChannelIDs,
            lastChannelID: userStore.lastChannelRecall.currentChannelID,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids
        )
    }

    private var visibleLiveCategories: [ProviderCategory] {
        store.liveVisibleCategories(
            pinnedCategoryKeys: userStore.pinnedCategoryKeys,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            includeHidden: showHiddenCategories,
            kidsMode: userStore.activeProfile.isKids
        )
    }

    private func channelsForPill(_ pill: LiveDeskPill, allowedLive: [StreamItem]) -> [StreamItem] {
        if pill.kind == .allChannels {
            return allowedLive
        }
        if pill.kind == .categories {
            if let folderID = selectedFolderID {
                return LiveBroadcastDeskEngine.channelsInCategory(
                    folderID,
                    allLive: store.items(in: .live, categoryID: folderID),
                    liveCategories: store.categories[.live] ?? [],
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    includeHidden: showHiddenCategories,
                    kidsMode: userStore.activeProfile.isKids
                )
            }
            if visibleLiveCategories.count > 1 { return [] }
        }
        return LiveBroadcastDeskEngine.channels(
            for: pill,
            allLive: allowedLive,
            liveCategories: store.categories[.live] ?? [],
            favourites: availableFavourites,
            customLists: userStore.customChannelLists,
            recentChannelIDs: userStore.lastChannelRecall.recentChannelIDs,
            lastChannelID: userStore.lastChannelRecall.currentChannelID,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
    }

    var body: some View {
        let allowedLive = cachedAllowedLive
        let deskPills = buildPills(allLive: allowedLive)
        let currentPill = deskPills.first(where: { $0.id == selectedPillID }) ?? deskPills[0]
        let channels = channelsForPill(currentPill, allowedLive: allowedLive)
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                Text(t("Live TV"))
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: onOpenCustomLists) {
                    Label(t("Lists"), systemImage: "list.star")
                }
                .accessibilityLabel(t("Custom Channel Lists"))
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 10))
                if let onOpenTVGuide {
                    Button(action: onOpenTVGuide) {
                        Label(t("TV Guide"), systemImage: "calendar.day.timeline.left")
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 10))
                }
            }
            .font(.system(size: 24, weight: .semibold, design: .rounded))
            .padding(.horizontal, 54)
            .focusSection()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(deskPills) { pill in
                        let isSelected = pill.id == currentPill.id
                        Button {
                            if pill.kind == .categories {
                                if currentPill.kind == .categories {
                                    selectedFolderID = nil
                                } else {
                                    selectedPillID = pill.id
                                }
                            } else {
                                selectedFolderID = nil
                                selectedPillID = pill.id
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: pill.icon)
                                    .font(.system(size: 21, weight: .bold))
                                Text(t(pill.title))
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(isSelected ? .black : .white.opacity(0.90))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(isSelected ? theme.accent : Color.white.opacity(0.09)))
                        }
                        .buttonStyle(OzPillButtonStyle())
                        .accessibilityIdentifier("live.pill.\(pill.id)")
                    }
                }
                .padding(.horizontal, 54)
                .padding(.vertical, 8)
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollClipDisabled()
            .focusSection()

            lowerBrowsePane(pill: currentPill, channels: channels)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selectedFolderID) { oldFolder, newFolder in
            if oldFolder != nil && newFolder == nil {
                returnedToCategoriesFromFolder = true
            } else if oldFolder == nil && newFolder != nil {
                enteredFolderFromCategories = true
            }
        }
        .onDisappear {
            folderFocusRestoreTask?.cancel()
        }
    }

    @ViewBuilder
    private func lowerBrowsePane(pill: LiveDeskPill, channels: [StreamItem]) -> some View {
        if pill.kind == .categories {
            if let folderID = selectedFolderID {
                let folderName = (store.categories[.live] ?? []).first(where: { $0.id == folderID })?.name ?? t("Categories")
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        Button {
                            returnedToCategoriesFromFolder = true
                            selectedFolderID = nil
                        } label: {
                            Label(t("Categories"), systemImage: "chevron.left")
                                .font(.system(size: 23, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(OzPillButtonStyle())

                        Text(folderName)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(tf("{1} channels", channels.count.formatted()))
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(theme.accent.opacity(0.15), in: Capsule())

                        Spacer()
                    }
                    .padding(.horizontal, 54)
                    .focusSection()

                    if channels.isEmpty {
                        VStack(spacing: 10) {
                            Spacer()
                            Image(systemName: "tv.slash")
                                .font(.system(size: 42))
                                .foregroundStyle(.white.opacity(0.45))
                            Text(t("This category is empty"))
                                .font(.system(size: 28, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.75))
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        channelBrowser(pill: pill, channels: channels)
                    }
                }
            } else if visibleLiveCategories.count <= 1 && !channels.isEmpty {
                channelBrowser(pill: pill, channels: channels)
            } else {
                inlineCategoriesGridView()
            }
        } else {
            channelBrowser(pill: pill, channels: channels)
        }
    }

    private func inlineCategoriesGridView() -> some View {
        let allLiveCategories = store.categories[.live] ?? []
        let hiddenCount = allLiveCategories.filter { userStore.isCategoryHidden($0.id, in: .live) }.count
        let categories = visibleLiveCategories
        let previews = store.categoryPreviews[.live] ?? [:]
        let cols = 3
        let rowCount = (categories.count + cols - 1) / cols
        let target = lastFocusedFolderID.flatMap { saved in
            categories.contains(where: { $0.id == saved }) ? saved : nil
        } ?? categories.first?.id
        let targetRow = target.flatMap { id in categories.firstIndex(where: { $0.id == id }) }.map { $0 / cols } ?? 0
        let shouldFocus = returnedToCategoriesFromFolder || autoFocusOnAppear

        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    if !userStore.activeProfile.isKids && (hiddenCount > 0 || showHiddenCategories) {
                        HStack {
                            Spacer()
                            Button {
                                if showHiddenCategories {
                                    showHiddenCategories = false
                                } else if hasParentalPIN {
                                    onUnlockHiddenCategories()
                                } else {
                                    showHiddenCategories = true
                                }
                            } label: {
                                Label(
                                    showHiddenCategories ? t("Hide Hidden") : tf("Hidden ({1})", "\(hiddenCount)"),
                                    systemImage: showHiddenCategories ? "eye.slash" : "eye"
                                )
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.11), in: Capsule())
                            }
                            .buttonStyle(OzPillButtonStyle())
                        }
                        .padding(.horizontal, 54)
                    }

                    LazyVStack(spacing: 20) {
                        ForEach(0..<rowCount, id: \.self) { rowIdx in
                            let start = rowIdx * cols
                            let end = min(start + cols, categories.count)
                            HStack(spacing: 22) {
                                ForEach(start..<end, id: \.self) { idx in
                                    let category = categories[idx]
                                    let preview = previews[category.id]
                                    let count = preview?.itemCount ?? 0
                                    let isPinned = userStore.isPinnedCategory(category.id, in: .live)
                                    let isHidden = userStore.isCategoryHidden(category.id, in: .live)
                                    Button {
                                        lastFocusedFolderID = category.id
                                        enteredFolderFromCategories = true
                                        selectedFolderID = category.id
                                    } label: {
                                        TVPosterWallCategoryTile(
                                            title: category.name,
                                            countText: isHidden ? tf("Hidden · {1} channels", count.formatted()) : tf("{1} channels", count.formatted()),
                                            artworkURLs: preview?.artworkURLs ?? [],
                                            fallbackIcon: "tv.fill",
                                            isPinned: isPinned,
                                            isHidden: isHidden,
                                            isLiveLogos: true,
                                            height: 148
                                        )
                                    }
                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.04, fillOnFocus: false, focusBorderColor: theme.accent))
                                    .focused($focusedFolderID, equals: category.id)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityIdentifier("live.category.\(category.id)")
                                    .contextMenu {
                                        Button {
                                            userStore.togglePinnedCategory(category.id, in: .live)
                                        } label: {
                                            Label(
                                                    isPinned ? t("Unpin Category") : t("Pin Category to Top"),
                                                    systemImage: isPinned ? "pin.slash" : "pin"
                                            )
                                        }
                                        Button(role: isHidden ? nil : .destructive) {
                                            userStore.toggleCategoryHidden(category.id, in: .live)
                                        } label: {
                                            Label(
                                                    isHidden ? t("Unhide Category") : t("Hide Category"),
                                                    systemImage: isHidden ? "eye" : "eye.slash"
                                            )
                                        }
                                    }
                                }
                                if end - start < cols {
                                    ForEach(0..<(cols - (end - start)), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            .id(rowIdx)
                        }
                    }
                    .padding(.horizontal, 54)
                    .padding(.vertical, 14)
                }
            }
            .defaultFocus($focusedFolderID, (shouldFocus && targetRow == 0) ? target : nil, priority: .userInitiated)
            .onChange(of: focusedFolderID) { _, newValue in
                guard let newValue else { return }
                if let pending = restoringFolderTargetID {
                    if newValue == pending {
                        restoringFolderTargetID = nil
                        folderFocusRestoreTask?.cancel()
                    } else {
                        return
                    }
                }
                onContentFocused?()
                lastFocusedFolderID = newValue
            }
            .onAppear {
                returnedToCategoriesFromFolder = false
                guard let target else { return }
                folderFocusRestoreTask?.cancel()
                restoringFolderTargetID = shouldFocus ? target : nil
                folderFocusRestoreTask = Task { @MainActor in
                    defer {
                        if restoringFolderTargetID == target {
                            restoringFolderTargetID = nil
                        }
                    }
                    if targetRow > 0 {
                        proxy.scrollTo(targetRow, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(targetRow, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
                    }
                    if shouldFocus {
                        focusedFolderID = nil
                        try? await Task.sleep(for: .milliseconds(25))
                        guard !Task.isCancelled else { return }
                        focusedFolderID = target
                        for delayMs in [120, 220] {
                            try? await Task.sleep(for: .milliseconds(delayMs))
                            guard !Task.isCancelled, restoringFolderTargetID == target, focusedFolderID != target else { return }
                            if targetRow > 0 {
                                proxy.scrollTo(targetRow, anchor: .center)
                                try? await Task.sleep(for: .milliseconds(60))
                                guard !Task.isCancelled, restoringFolderTargetID == target, focusedFolderID != target else { return }
                            }
                            focusedFolderID = target
                        }
                    }
                }
            }
            .onChange(of: focusTrigger) { _, _ in
                guard let target else { return }
                folderFocusRestoreTask?.cancel()
                folderFocusRestoreTask = Task { @MainActor in
                    if targetRow > 0 {
                        proxy.scrollTo(targetRow, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(60))
                        guard !Task.isCancelled else { return }
                    }
                    focusedFolderID = target
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    if focusedFolderID != target {
                        focusedFolderID = target
                    }
                }
            }
        }
        .focusSection()
    }

    @ViewBuilder
    private func channelBrowser(pill: LiveDeskPill, channels: [StreamItem]) -> some View {
        if channels.isEmpty {
            ContentUnavailableView(t("No Channels in This View"), systemImage: "tv.slash")
        } else {
            TVLiveChannelBrowser(
                channels: channels,
                store: store,
                userStore: userStore,
                showsRecentActions: pill.kind == .recentlyPlayed,
                liveCachingMs: liveCachingMs,
                isLowDataActive: isLowDataActive,
                isPreviewPaused: isPreviewPaused,
                lastFocusedChannelID: $lastFocusedChannelID,
                focusTrigger: focusTrigger,
                autoFocusOnAppear: enteredFolderFromCategories || autoFocusOnAppear,
                onContentFocused: onContentFocused,
                resolvePlaybackURL: resolvePlaybackURL,
                onPlay: onPlayFullscreen,
                onToggleFavourite: onToggleFavourite
            )
            .id("\(pill.id)-\(selectedFolderID ?? "root")")
            .onDisappear {
                enteredFolderFromCategories = false
            }
        }
    }
}

private struct TVLiveChannelBrowser: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme
    let channels: [StreamItem]
    let store: IPTVStore
    let userStore: UserLibraryStore
    let showsRecentActions: Bool
    let liveCachingMs: Int
    let isLowDataActive: Bool
    let isPreviewPaused: Bool
    @Binding var lastFocusedChannelID: String?
    let focusTrigger: Int
    let autoFocusOnAppear: Bool
    var onContentFocused: (() -> Void)? = nil
    let resolvePlaybackURL: (StreamItem) -> URL?
    let onPlay: (StreamItem, [StreamItem]) -> Void
    let onToggleFavourite: (StreamItem) -> Void

    private static let pageSize = 120

    @FocusState private var focusedChannelID: String?
    @State private var inspectedChannelID: String?
    @State private var visibleCount: Int = pageSize
    @State private var channelFocusRestoreTask: Task<Void, Never>?
    @StateObject private var previewBox = OzVLCPlayerBox()
    @State private var previewSurfaceID = UUID()
    @State private var isPreviewPlaying = false
    @AppStorage("ozotv.livePreviewMuted.v1") private var isPreviewMuted = false
    @State private var activePreviewChannelID: String?
    @State private var isNavigatingAway = false
    @State private var previewRetryCount = 0
    @State private var previewRetryToken = 0
    @State private var previewRetryTask: Task<Void, Never>?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private func tf(_ key: String, _ args: String...) -> String {
        var text = t(key)
        for (idx, arg) in args.enumerated() {
            text = text.replacingOccurrences(of: "{\(idx + 1)}", with: arg)
        }
        return text
    }

    private func inspectedChannel(in visible: [StreamItem]) -> StreamItem? {
        let id = focusedChannelID ?? inspectedChannelID ?? lastFocusedChannelID
        if let id {
            if let match = visible.first(where: { $0.id == id }) {
                return match
            }
            if let cached = store.item(withID: id, in: .live), channels.contains(where: { $0.id == cached.id }) {
                return cached
            }
        }
        return visible.first
    }

    private func ensureVisible(channelID: String?) {
        guard let channelID,
              let idx = channels.firstIndex(where: { $0.id == channelID }),
              idx >= visibleCount else { return }
        visibleCount = min(channels.count, ((idx / Self.pageSize) + 1) * Self.pageSize)
    }

    private func expandVisibleIfNeeded(for channelID: String, visible: [StreamItem]) {
        guard visibleCount < channels.count else { return }
        if let idx = visible.firstIndex(where: { $0.id == channelID }), idx >= visible.count - 15 {
            visibleCount = min(channels.count, visibleCount + Self.pageSize)
        }
    }

    var body: some View {
        let effectiveCount = min(channels.count, visibleCount)
        let visible = Array(channels.prefix(effectiveCount))
        let inspected = inspectedChannel(in: visible)
        HStack(alignment: .top, spacing: 36) {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 12) {
                        ForEach(visible) { channel in
                            channelRow(channel, isInspected: inspected?.id == channel.id)
                        }
                        if visible.count < channels.count {
                            Button {
                                visibleCount = min(channels.count, visibleCount + Self.pageSize)
                            } label: {
                                Label(
                                    tf("Show more channels ({1} of {2})", visible.count.formatted(), channels.count.formatted()),
                                    systemImage: "plus.circle"
                                )
                                .font(.system(size: 24, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                            }
                            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 18, verticalPadding: 10))
                        }
                    }
                    .padding(10)
                }
                .onAppear {
                    let target = lastFocusedChannelID.flatMap { saved in
                        channels.contains(where: { $0.id == saved }) ? saved : nil
                    } ?? inspected?.id ?? channels.first?.id
                    guard let target else { return }
                    let expanded = (channels.firstIndex(where: { $0.id == target }) ?? 0) >= visibleCount
                    ensureVisible(channelID: target)
                    let needsScroll = target != channels.first?.id
                    let shouldFocus = autoFocusOnAppear
                    channelFocusRestoreTask?.cancel()
                    channelFocusRestoreTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(expanded ? 80 : 60))
                        guard !Task.isCancelled else { return }
                        if needsScroll {
                            proxy.scrollTo(target, anchor: .center)
                            try? await Task.sleep(for: .milliseconds(60))
                            guard !Task.isCancelled else { return }
                        }
                        if shouldFocus {
                            focusedChannelID = target
                            try? await Task.sleep(for: .milliseconds(120))
                            guard !Task.isCancelled else { return }
                            if focusedChannelID != target {
                                if needsScroll { proxy.scrollTo(target, anchor: .center) }
                                focusedChannelID = target
                            }
                        }
                    }
                }
                .onChange(of: focusTrigger) { _, _ in
                    let target = lastFocusedChannelID.flatMap { saved in
                        channels.contains(where: { $0.id == saved }) ? saved : nil
                    } ?? inspectedChannel(in: visible)?.id ?? channels.first?.id
                    guard let target else { return }
                    let expanded = (channels.firstIndex(where: { $0.id == target }) ?? 0) >= visibleCount
                    ensureVisible(channelID: target)
                    channelFocusRestoreTask?.cancel()
                    channelFocusRestoreTask = Task { @MainActor in
                        if expanded {
                            try? await Task.sleep(for: .milliseconds(35))
                            guard !Task.isCancelled else { return }
                        }
                        proxy.scrollTo(target, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(50))
                        guard !Task.isCancelled else { return }
                        focusedChannelID = target
                        try? await Task.sleep(for: .milliseconds(120))
                        guard !Task.isCancelled else { return }
                        if focusedChannelID == nil {
                            focusedChannelID = target
                        }
                    }
                }
                .onChange(of: focusedChannelID) { _, id in
                    if let id {
                        onContentFocused?()
                        inspectedChannelID = id
                        lastFocusedChannelID = id
                        expandVisibleIfNeeded(for: id, visible: visible)
                    }
                }
            }
            .frame(width: 640)
            .focusSection()

            if let inspected {
                channelCard(inspected)
                    .focusSection()
            }
        }
        .padding(.horizontal, 54)
        .padding(.bottom, 28)
        .task(id: "\(inspected?.id ?? "")|\(isPreviewPaused)|\(isLowDataActive)|\(previewRetryToken)") {
            guard !isPreviewPaused, !isLowDataActive, !isNavigatingAway, let target = inspected else {
                if isPreviewPaused || isLowDataActive {
                    retirePreviewPlayer()
                } else {
                    stopPreview()
                }
                return
            }
            if activePreviewChannelID == target.id {
                return
            }
            let isRetrySameChannel = previewRetryCount > 0 && inspectedChannelID == target.id
            stopPreview(resetRetryBudget: !isRetrySameChannel)
            // Wait ~1.1s on the focused channel so rapid surfing doesn't open streams unnecessarily
            try? await Task.sleep(for: .milliseconds(isRetrySameChannel ? 300 : 1100))
            guard !Task.isCancelled, !isPreviewPaused, !isLowDataActive, !isNavigatingAway else { return }
            await OzVLCPlayerConfig.awaitPendingRetirements()
            guard !Task.isCancelled, !isPreviewPaused, !isLowDataActive, !isNavigatingAway,
                  let url = resolvePlaybackURL(target),
                  let media = VLCMedia(url: url) else { return }

            let sessionGen = previewBox.beginNewSession()
            let targetID = target.id
            let box = previewBox
            activePreviewChannelID = targetID
            box.delegateProxy.onStateChanged = { [weak box] newState, eventGen in
                guard let box, eventGen == sessionGen, eventGen == box.generation else { return }
                if activePreviewChannelID == nil {
                    // Guard against an async-queued play() arriving after stopPreview() ran.
                    if newState == .opening || newState == .playing {
                        box.player.stop()
                    }
                    return
                }
                guard activePreviewChannelID == targetID else { return }
                switch newState {
                case .playing:
                    previewRetryCount = 0
                    applyPreviewAudio()
                    isPreviewPlaying = true
                case .stopped, .error:
                    isPreviewPlaying = false
                    activePreviewChannelID = nil
                    if previewRetryCount < 2, !isPreviewPaused, !isLowDataActive, !isNavigatingAway {
                        previewRetryCount += 1
                        previewRetryTask?.cancel()
                        previewRetryTask = Task {
                            try? await Task.sleep(for: .seconds(2.5))
                            guard !Task.isCancelled, !isPreviewPaused, !isLowDataActive, !isNavigatingAway else { return }
                            previewRetryToken &+= 1
                        }
                    }
                default:
                    break
                }
            }

            let caching = LiveCachingPolicy.effectiveCachingMs(configuredMs: liveCachingMs, isLowData: isLowDataActive)
            media.addOption(":network-caching=\(caching)")
            media.addOption(":live-caching=\(caching)")
            media.addOption(":spdif=0")
            let player = previewBox.player
            player.media = media
            applyPreviewAudio()
            previewBox.markPlaybackStarted()
            player.play()
        }
        .onAppear {
            isNavigatingAway = false
        }
        .onChange(of: isPreviewPaused) { _, paused in
            if !paused { isNavigatingAway = false }
        }
        .onChange(of: isPreviewMuted) { _, _ in
            applyPreviewAudio()
        }
        .onDisappear {
            channelFocusRestoreTask?.cancel()
            retirePreviewPlayer()
        }
    }

    private func stopPreview(resetRetryBudget: Bool = true) {
        previewRetryTask?.cancel()
        previewRetryTask = nil
        if resetRetryBudget {
            previewRetryCount = 0
        }
        isPreviewPlaying = false
        activePreviewChannelID = nil
        let box = previewBox
        let stopGen = box.beginNewSession()
        box.delegateProxy.onStateChanged = { [weak box] newState, eventGen in
            guard let box, eventGen == stopGen, eventGen == box.generation else { return }
            if newState == .opening || newState == .playing {
                box.player.stop()
            }
        }
        box.player.stop()
    }

    private func retirePreviewPlayer() {
        previewRetryTask?.cancel()
        previewRetryTask = nil
        previewRetryCount = 0
        isPreviewPlaying = false
        activePreviewChannelID = nil
        previewBox.retireAndReset()
        previewSurfaceID = UUID()
    }

    private func applyPreviewAudio() {
        let player = previewBox.player
        player.audio?.passthrough = false
        if isPreviewMuted {
            player.equalizer = nil
            player.audio?.isMuted = true
            player.audio?.volume = 0
        } else {
            let eq = VLCAudioEqualizer()
            eq.preAmplification = -18.0
            for band in eq.bands {
                band.amplification = -4.0
            }
            player.equalizer = eq
            player.audio?.isMuted = false
            player.audio?.volume = 25
        }
    }

    private func play(_ channel: StreamItem) {
        isNavigatingAway = true
        retirePreviewPlayer()
        lastFocusedChannelID = channel.id
        onPlay(channel, channels)
    }

    private func channelRow(_ channel: StreamItem, isInspected: Bool) -> some View {
        let isFavourite = userStore.isFavourite(channel, in: .live)
        return Button {
            play(channel)
        } label: {
            HStack(spacing: 16) {
                logo(channel, size: 72)
                Text(channel.name)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isFavourite {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.pink)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(isInspected ? theme.accent.opacity(0.16) : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.02, fillOnFocus: true))
        .focused($focusedChannelID, equals: channel.id)
        .id(channel.id)
        .accessibilityIdentifier("live.channel.\(channel.id)")
        .contextMenu {
            Button {
                onToggleFavourite(channel)
            } label: {
                Label(isFavourite ? t("Remove from Favourites") : t("Add to Favourites"), systemImage: isFavourite ? "heart.slash" : "heart")
            }
            if showsRecentActions {
                Button(t("Remove"), role: .destructive) {
                    userStore.removeRecentLiveChannel(channel.id)
                }
            }
        }
    }

    private func channelCard(_ channel: StreamItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Button {
                play(channel)
            } label: {
                ZStack(alignment: .topLeading) {
                    if !isLowDataActive {
                        DeskLiveVideoSurface(playerBox: previewBox)
                            .id(previewSurfaceID)
                    } else {
                        Color.black
                    }

                    if !isPreviewPlaying || isLowDataActive || isPreviewPaused {
                        ZStack {
                            (isLowDataActive || isPreviewPaused ? Color.black : Color.black.opacity(0.80))
                            VStack(spacing: 12) {
                                logo(channel, size: 132)
                                Text(isLowDataActive ? t("Click to Watch Live") : t("Tuning live preview…"))
                                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Circle().fill(.red).frame(width: 9, height: 9)
                            .accessibilityHidden(true)
                        Text(t("LIVE"))
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.68), in: Capsule())
                    .padding(14)
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxHeight: 390)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.02))

            HStack(spacing: 16) {
                logo(channel, size: 78)
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.name)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .lineLimit(2)
                    if let category = store.categoryName(for: channel, in: .live) {
                        Text(category)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 14) {
                Button {
                    play(channel)
                } label: {
                    Label(t("Watch Fullscreen"), systemImage: "play.fill")
                }
                .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                if !isLowDataActive {
                    Button {
                        isPreviewMuted.toggle()
                    } label: {
                        Label(isPreviewMuted ? t("Unmute") : t("Mute"), systemImage: isPreviewMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 12))
                }
            }
            .font(.system(size: 23, weight: .semibold, design: .rounded))
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 22))
    }

    private func logo(_ channel: StreamItem, size: CGFloat) -> some View {
        OzResilientImage(urls: [channel.artwork], contentMode: .fit) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: size / 2.5))
                .foregroundStyle(theme.accent)
        }
        .padding(8)
        .frame(width: size, height: size * 0.72)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }
}

struct TVLiveBroadcastMatchCard: View {
    @Environment(\.ozTheme) private var theme
    let match: LiveBroadcastMatch
    let hasAlert: Bool

    var body: some View {
        let progURL = StreamItem.parseArtworkURL(match.program.iconURLString, isBackdrop: true)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                    OzResilientImage(urls: [progURL, match.channel.artwork], contentMode: .fit) {
                        Image(systemName: match.program.isSportsProgram ? "sportscourt.fill" : "tv.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(theme.accent)
                    }
                    .padding(6)
                }
                .frame(width: 78, height: 54)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(match.isAiringNow ? "LIVE NOW" : match.program.start.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(match.isAiringNow ? Color.green : theme.accent, in: Capsule())
                        if match.matchedVODMovie != nil {
                            Text("ON-DEMAND")
                                .font(.system(size: 16, weight: .heavy, design: .rounded))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(theme.accent.opacity(0.18), in: Capsule())
                        } else if !match.isAiringNow && hasAlert {
                            Image(systemName: "bell.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.yellow)
                        }
                    }
                    Text(match.channel.name)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.70))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Text(match.program.title)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)

            if let sub = match.program.subtitle, !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(theme.accent.opacity(0.92))
                    .lineLimit(1)
            } else {
                Text("\(match.program.start.formatted(date: .omitted, time: .shortened)) – \(match.program.end.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            if match.isAiringNow, let p = match.program.progress(at: .now) {
                ProgressView(value: p)
                    .tint(theme.accent)
            }
        }
        .padding(18)
        .frame(width: 410, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )
        )
    }
}

#endif

// MARK: - OzOTV 3.0 Shared (tvOS + iOS): Cast & Crew Cross-Catalog Sheet

struct InSightPersonCatalogSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    let person: InSightPerson
    let matches: [(section: LibrarySection, item: StreamItem)]
    var loadMore: (() async -> [(section: LibrarySection, item: StreamItem)])? = nil
    let onSelect: (LibrarySection, StreamItem) -> Void

    @State private var resolvedMatches: [(section: LibrarySection, item: StreamItem)] = []
    @State private var isLoadingFilmography = false
    @State private var didFinishLookup = false
    #if os(tvOS)
    @FocusState private var focusedItemKey: String?
    #endif

    private var displayedMatches: [(section: LibrarySection, item: StreamItem)] {
        resolvedMatches.isEmpty ? matches : resolvedMatches
    }

    private func focusKey(for entry: (section: LibrarySection, item: StreamItem)) -> String {
        "\(entry.section.id)::\(entry.item.id)"
    }

    var body: some View {
        #if os(tvOS)
        OzTVModalShell(
            style: .fullScreen,
            title: person.name,
            subtitle: L10n.t(person.role.rawValue, language: lang)
                + (displayedMatches.isEmpty ? "" : " · \(displayedMatches.count)"),
            onClose: { dismiss() },
            trailingHeader: {
                if isLoadingFilmography && !displayedMatches.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().tint(theme.accent)
                        Text("Finding more…")
                            .font(.system(size: 19, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
            }
        ) {
            if isLoadingFilmography && displayedMatches.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    ProgressView().tint(theme.accent)
                    Text("Searching your library for \(person.name)…")
                        .font(.system(size: 24, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else if displayedMatches.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "film.stack")
                        .font(.system(size: 50))
                        .foregroundStyle(.white.opacity(0.38))
                    Text("No other titles featuring \(person.name) were found in your library.")
                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 60)
            } else {
                ScrollView(.vertical) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 26), count: 5),
                        spacing: 30
                    ) {
                        ForEach(displayedMatches.map { (key: focusKey(for: $0), entry: $0) }, id: \.key) { row in
                            let entry = row.entry
                            let key = row.key
                            Button {
                                dismiss()
                                onSelect(entry.section, entry.item)
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    ZStack(alignment: .topLeading) {
                                        OzResilientImage(
                                            urls: [entry.item.artwork, entry.item.backdrop],
                                            contentMode: .fill,
                                            fallbackTitle: entry.item.name,
                                            allowIMDbRescue: true
                                        ) {
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .fill(Color.white.opacity(0.08))
                                        }
                                        .frame(height: 310)
                                        .frame(maxWidth: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                                        Text(entry.section.localizedName(in: lang).uppercased())
                                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(theme.accent, in: Capsule())
                                            .padding(10)
                                    }

                                    Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                        .font(.system(size: 24, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.94))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .topLeading)
                                        .padding(.horizontal, 6)
                                        .padding(.bottom, 6)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.05, fillOnFocus: true))
                            .focused($focusedItemKey, equals: key)
                        }
                    }
                    .padding(.horizontal, 54)
                    .padding(.vertical, 24)
                }
                .focusSection()
            }
        }
        .task(id: person.id) {
            resolvedMatches = matches
            if focusedItemKey == nil, let first = matches.first {
                focusedItemKey = focusKey(for: first)
            }
            guard let loadMore, !didFinishLookup else { return }
            isLoadingFilmography = true
            let fetched = await loadMore()
            if !Task.isCancelled {
                resolvedMatches = fetched
                didFinishLookup = true
                if focusedItemKey == nil, let first = fetched.first {
                    focusedItemKey = focusKey(for: first)
                }
            }
            isLoadingFilmography = false
        }
        #else
        NavigationStack {
            ZStack {
                Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()

                if isLoadingFilmography && displayedMatches.isEmpty {
                    VStack(spacing: 14) {
                        ProgressView().tint(theme.accent)
                        Text("Searching your library for \(person.name)…")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                } else if displayedMatches.isEmpty {
                    ContentUnavailableView(
                        person.name,
                        systemImage: "film.stack",
                        description: Text("No other titles featuring \(person.name) were found in your library.")
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if isLoadingFilmography {
                                HStack(spacing: 10) {
                                    ProgressView().tint(theme.accent)
                                    Text("Finding more titles in your library…")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.70))
                                }
                                .padding(.horizontal, 28)
                                .padding(.top, 16)
                            }
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 145, maximum: 220), spacing: 18)],
                                spacing: 22
                            ) {
                                ForEach(Array(displayedMatches.enumerated()), id: \.offset) { _, entry in
                                    Button {
                                        dismiss()
                                        onSelect(entry.section, entry.item)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            ZStack(alignment: .topLeading) {
                                                OzResilientImage(
                                                    urls: [entry.item.artwork, entry.item.backdrop],
                                                    contentMode: .fill,
                                                    fallbackTitle: entry.item.name,
                                                    allowIMDbRescue: true
                                                ) {
                                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                        .fill(Color.white.opacity(0.08))
                                                }
                                                .frame(height: 225)
                                                .frame(maxWidth: .infinity)
                                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                                                Text(entry.section.localizedName(in: lang).uppercased())
                                                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                                                    .foregroundStyle(.black)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(theme.accent, in: Capsule())
                                                    .padding(8)
                                            }

                                            Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(24)
                        }
                    }
                }
            }
            .navigationTitle("\(person.name) · \(L10n.t(person.role.rawValue, language: lang))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("Close", language: lang)) { dismiss() }
                }
            }
            .task(id: person.id) {
                resolvedMatches = matches
                guard let loadMore, !didFinishLookup else { return }
                isLoadingFilmography = true
                let fetched = await loadMore()
                if !Task.isCancelled {
                    resolvedMatches = fetched
                    didFinishLookup = true
                }
                isLoadingFilmography = false
            }
        }
        #endif
    }
}

// MARK: - Phase C (iOS / iPadOS): Second-Screen Companion Dock & Remote Control Sheet

#if os(iOS)
struct IOSCompanionDockBar: View {
    @Environment(\.ozTheme) private var theme
    let lanSync: NearbyProviderSync
    let onTapOpenRemote: () -> Void

    private var activePeer: NearbyProviderSync.Peer? {
        lanSync.companionTVPeers.first
    }

    var body: some View {
        if let peer = activePeer {
            let status = lanSync.remotePeerStatus[peer.name]
            HStack(spacing: 12) {
                Button(action: onTapOpenRemote) {
                    HStack(spacing: 10) {
                        Image(systemName: "appletv.fill")
                            .font(.headline)
                            .foregroundStyle(theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Controlling \(peer.name)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(theme.accent)
                            Text(status?.title ?? "Connected · Tap for Remote")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    let cmd = CompanionCommand(action: .playPause, seconds: nil, payload: nil, senderName: UIDevice.current.name)
                    lanSync.sendCompanionCommand(cmd, to: peer)
                } label: {
                    Image(systemName: (status?.isPlaying == true) ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    let cmd = CompanionCommand(action: .toggleMute, seconds: nil, payload: nil, senderName: UIDevice.current.name)
                    lanSync.sendCompanionCommand(cmd, to: peer)
                } label: {
                    Image(systemName: (status?.isMuted == true) ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.accent.opacity(0.45), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.42), radius: 12, y: 4)
            .padding(.horizontal, 14)
        }
    }
}

struct IOSCompanionRemoteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    let lanSync: NearbyProviderSync

    @State private var selectedPeerName: String = ""

    private var activePeer: NearbyProviderSync.Peer? {
        lanSync.companionTVPeers.first(where: { $0.name == selectedPeerName }) ?? lanSync.companionTVPeers.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if lanSync.companionTVPeers.count > 1 {
                        Picker("Apple TV", selection: $selectedPeerName) {
                            ForEach(lanSync.companionTVPeers) { peer in
                                Text(peer.name).tag(peer.name)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                    }

                    if let peer = activePeer {
                        let status = lanSync.remotePeerStatus[peer.name]
                        VStack(spacing: 10) {
                            OzResilientImage(urls: [status?.artworkURL], contentMode: .fill) {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                                    .overlay(
                                        Image(systemName: "appletv.fill")
                                            .font(.system(size: 46))
                                            .foregroundStyle(theme.accent)
                                    )
                            }
                            .frame(width: 248, height: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                            Text(status?.title ?? peer.name)
                                .font(.title3.weight(.bold))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                            Text(status?.subtitle ?? "Ready on Wi-Fi")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            // OzOTV 3.0 InSight Metadata Badges
                            HStack(spacing: 8) {
                                if let rating = status?.rating, !rating.isEmpty {
                                    Text("★ \(rating)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.yellow)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.white.opacity(0.10), in: Capsule())
                                }
                                if let age = status?.ageRating, !age.isEmpty {
                                    Text(age)
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.white.opacity(0.10), in: Capsule())
                                }
                                if let src = status?.sourceLabel, !src.isEmpty {
                                    Text(src)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(theme.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(theme.accent.opacity(0.14), in: Capsule())
                                }
                                if let ends = status?.endsAtText, !ends.isEmpty {
                                    Label("Ends \(ends)", systemImage: "clock")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if let dur = status?.durationSeconds, dur > 10, let pos = status?.positionSeconds {
                                VStack(spacing: 4) {
                                    ProgressView(value: min(max(pos / dur, 0), 1))
                                        .tint(theme.accent)
                                    HStack {
                                        Text(PlaybackClock.format(pos))
                                        Spacer()
                                        Text(PlaybackClock.format(dur))
                                    }
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 28)
                                .padding(.top, 4)
                            }
                        }

                        // Transport Controls
                        HStack(spacing: 24) {
                            remoteCircleButton("backward.end.fill") {
                                send(.zapPrevious, to: peer)
                            }
                            remoteCircleButton("gobackward.15") {
                                send(.seekDelta, seconds: -15, to: peer)
                            }
                            Button {
                                send(.playPause, to: peer)
                            } label: {
                                Image(systemName: (status?.isPlaying == true) ? "pause.fill" : "play.fill")
                                    .font(.title.weight(.bold))
                                    .foregroundStyle(.black)
                                    .frame(width: 68, height: 68)
                                    .background(theme.accent, in: Circle())
                            }
                            remoteCircleButton("goforward.15") {
                                send(.seekDelta, seconds: 15, to: peer)
                            }
                            remoteCircleButton("forward.end.fill") {
                                send(.zapNext, to: peer)
                            }
                        }

                        // OzOTV 3.0 Track, Source & Audio Quick Controls
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                            Button {
                                send(.toggleMute, to: peer)
                            } label: {
                                Label((status?.isMuted == true) ? "Unmute" : "Mute", systemImage: (status?.isMuted == true) ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                send(.cycleAudioTrack, to: peer)
                            } label: {
                                Label("Audio", systemImage: "waveform")
                                    .font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                send(.cycleSubtitles, to: peer)
                            } label: {
                                Label("Subtitles", systemImage: "captions.bubble")
                                    .font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                send(.switchSource, to: peer)
                            } label: {
                                Label("Source", systemImage: "sparkles.tv")
                                    .font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                lanSync.refreshCompanionStatus(for: peer)
                            } label: {
                                Label("Sync", systemImage: "arrow.clockwise")
                                    .font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.horizontal, 20)

                        // OzOTV 3.0 Second-Screen InSight Panel
                        if (status?.plot?.isEmpty == false) || (status?.cast?.isEmpty == false) || (status?.director?.isEmpty == false) {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("InSight · Now Playing", systemImage: "sparkles.rectangle.stack.fill")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(theme.accent)

                                if let plot = status?.plot, !plot.isEmpty {
                                    Text(plot)
                                        .font(.footnote)
                                        .foregroundStyle(.white.opacity(0.86))
                                        .lineLimit(4)
                                }

                                if let dir = status?.director, !dir.isEmpty {
                                    Text("Director: \(dir)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }

                                if let castList = status?.cast, !castList.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(castList, id: \.self) { actor in
                                                Text(actor)
                                                    .font(.caption.weight(.semibold))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(Color.white.opacity(0.10), in: Capsule())
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .padding(.horizontal, 20)
                        }

                        Text("Tip: Use Tonight's Swipe-to-Couch deck on Home to flick through picks and beam straight to \(peer.name).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    } else {
                        ContentUnavailableView(
                            "No Apple TV Connected",
                            systemImage: "appletv",
                            description: Text("Open OzOTV on an Apple TV on the same Wi-Fi network to control it from your iPhone.")
                        )
                    }
                }
                .padding(.vertical, 18)
            }
            .navigationTitle("Apple TV InSight Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if selectedPeerName.isEmpty, let first = lanSync.companionTVPeers.first {
                    selectedPeerName = first.name
                }
                if let peer = activePeer {
                    lanSync.refreshCompanionStatus(for: peer)
                }
            }
            .task(id: activePeer?.name) {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled, let peer = activePeer else { break }
                    lanSync.refreshCompanionStatus(for: peer)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func remoteCircleButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(0.12), in: Circle())
        }
    }

    private func send(_ action: CompanionCommand.Action, seconds: Double? = nil, to peer: NearbyProviderSync.Peer) {
        let cmd = CompanionCommand(action: action, seconds: seconds, payload: nil, senderName: UIDevice.current.name)
        lanSync.sendCompanionCommand(cmd, to: peer)
    }
}

// MARK: - OzOTV 3.0 (iOS): "Tonight: Swipe-to-Couch" Interactive Discovery Deck

struct IOSSwipeToCouchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    let store: IPTVStore
    let userStore: UserLibraryStore
    let lanSync: NearbyProviderSync
    let resolvePlaybackURL: (StreamItem, LibrarySection) -> URL?
    let onPlayOnPhone: (LibrarySection, StreamItem, [StreamItem]) -> Void
    let onSentToTV: () -> Void

    @State private var deck: [(section: LibrarySection, item: StreamItem, reason: String)] = []
    @State private var currentIndex = 0
    @State private var dragOffset: CGSize = .zero
    @State private var activeVibe: ConciergeVibe = .surprise
    @State private var savedBannerText: String?

    private var currentCard: (section: LibrarySection, item: StreamItem, reason: String)? {
        guard currentIndex < deck.count else { return nil }
        return deck[currentIndex]
    }

    private var primaryTVPeer: NearbyProviderSync.Peer? {
        lanSync.discoveredPeers.first ?? lanSync.companionTVPeers.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.035, green: 0.045, blue: 0.08).ignoresSafeArea()

                VStack(spacing: 16) {
                    // Vibe selector strip
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ConciergeVibe.allCases) { vibe in
                                let selected = vibe == activeVibe
                                Button {
                                    activeVibe = vibe
                                    rebuildDeck()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: vibe.icon)
                                            .font(.caption.weight(.bold))
                                        Text(L10n.t(vibe.title, language: lang))
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundStyle(selected ? .black : .white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(selected ? theme.accent : Color.white.opacity(0.10)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }

                    if let card = currentCard {
                        let matchPct = OzMatchAndClockEngine.matchPercentage(
                            for: card.item,
                            section: card.section,
                            categoryName: store.categoryName(for: card.item, in: card.section),
                            mediaInfo: store.mediaInfoCache["\(card.section.id)-\(card.item.id)"],
                            tasteProfile: userStore.tasteProfile
                        )

                        ZStack(alignment: .bottomLeading) {
                            OzResilientImage(
                                urls: [card.item.artwork, card.item.backdrop],
                                contentMode: .fill,
                                fallbackTitle: card.item.name,
                                allowIMDbRescue: true
                            ) {
                                LinearGradient(
                                    colors: [theme.primaryIdle, Color(red: 0.06, green: 0.08, blue: 0.14)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()

                            LinearGradient(
                                colors: [.clear, .black.opacity(0.45), .black.opacity(0.95)],
                                startPoint: .top,
                                endPoint: .bottom
                            )

                            // Swipe stamps
                            VStack {
                                HStack {
                                    if dragOffset.width > 35 {
                                        Text("WATCH LATER")
                                            .font(.headline.weight(.black))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.green, lineWidth: 3))
                                            .rotationEffect(.degrees(-12))
                                    }
                                    Spacer()
                                    if dragOffset.width < -35 {
                                        Text("PASS")
                                            .font(.headline.weight(.black))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.orange, lineWidth: 3))
                                            .rotationEffect(.degrees(12))
                                    }
                                }
                                .padding(20)
                                Spacer()
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Text("\(matchPct)% Match")
                                        .font(.caption.weight(.heavy))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.green, in: Capsule())

                                    if let rating = TopShelfEntry.formatRating(card.item.rating) {
                                        Text("★ \(rating)")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.yellow)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(.black.opacity(0.65), in: Capsule())
                                    }

                                    if let year = TopShelfEntry.inferReleaseYear(from: card.item.name) {
                                        Text(String(year))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white.opacity(0.85))
                                    }

                                    ForEach(TopShelfEntry.inferQualityTags(from: card.item.name).prefix(1), id: \.self) { q in
                                        Text(q)
                                            .font(.caption2.weight(.heavy))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(.white.opacity(0.22), in: Capsule())
                                    }
                                }

                                Text(TopShelfEntry.cleanDisplayTitle(card.item.name))
                                    .font(.title2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)

                                Text(card.reason)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(theme.accent)
                                    .lineLimit(1)
                            }
                            .padding(20)
                        }
                        .frame(maxWidth: 360, maxHeight: 470)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.2)
                        )
                        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
                        .offset(x: dragOffset.width, y: dragOffset.height * 0.22)
                        .rotationEffect(.degrees(Double(dragOffset.width / 18)))
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    dragOffset = value.translation
                                }
                                .onEnded { value in
                                    if value.translation.width > 95 {
                                        saveCurrentToWatchLater(card)
                                    } else if value.translation.width < -95 {
                                        passCurrent(card)
                                    } else {
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                            dragOffset = .zero
                                        }
                                    }
                                }
                        )
                        .padding(.horizontal, 20)

                        // Tactile Couch Action Bar
                        HStack(spacing: 16) {
                            Button {
                                passCurrent(card)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.orange)
                                    .frame(width: 52, height: 52)
                                    .background(Color.white.opacity(0.10), in: Circle())
                            }

                            Button {
                                dismiss()
                                onPlayOnPhone(card.section, card.item, deck.suffix(from: currentIndex).map(\.item))
                            } label: {
                                Label("Play", systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 20)
                                    .frame(height: 52)
                                    .background(theme.accent, in: Capsule())
                            }

                            if let tvPeer = primaryTVPeer {
                                Button {
                                    beamToAppleTV(card, peer: tvPeer)
                                } label: {
                                    Label(tvPeer.name, systemImage: "appletv.fill")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .padding(.horizontal, 18)
                                        .frame(height: 52)
                                        .background(Color.white.opacity(0.16), in: Capsule())
                                }
                            }

                            Button {
                                saveCurrentToWatchLater(card)
                            } label: {
                                Image(systemName: "bookmark.fill")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.green)
                                    .frame(width: 52, height: 52)
                                    .background(Color.white.opacity(0.10), in: Circle())
                            }
                        }
                        .padding(.top, 4)
                    } else {
                        ContentUnavailableView(
                            "All Caught Up",
                            systemImage: "sparkles.tv",
                            description: Text("Shuffle another vibe above for fresh movie picks.")
                        )
                        Button("Shuffle Fresh Deck") {
                            rebuildDeck()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .foregroundStyle(.black)
                    }

                    if let savedBannerText {
                        Text(savedBannerText)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    }

                    Spacer(minLength: 6)
                }
                .padding(.top, 8)
            }
            .navigationTitle("Tonight · Swipe to Couch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                lanSync.startBrowsing()
                rebuildDeck()
            }
            .onDisappear {
                lanSync.stopBrowsing()
            }
        }
    }

    private func rebuildDeck() {
        currentIndex = 0
        dragOffset = .zero
        var seen: Set<String> = []
        var cards: [(section: LibrarySection, item: StreamItem, reason: String)] = []
        for _ in 0..<4 {
            if let res = PlaySomethingEngine.pick(
                items: store.items,
                categories: store.categories,
                watchHistory: userStore.watchHistory,
                favourites: userStore.favourites,
                watchLater: userStore.watchLater,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                tasteProfile: userStore.tasteProfile,
                kidsMode: userStore.activeProfile.isKids,
                vibe: activeVibe,
                excludingIDs: seen,
                mediaInfoCache: store.mediaInfoCache
            ) {
                for m in res.queue {
                    if seen.insert(m.id).inserted {
                        cards.append((.movies, m, res.reason))
                    }
                }
            }
        }
        deck = cards
    }

    private func passCurrent(_ card: (section: LibrarySection, item: StreamItem, reason: String)) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.18)) {
            dragOffset = CGSize(width: -420, height: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            dragOffset = .zero
            currentIndex += 1
        }
    }

    private func saveCurrentToWatchLater(_ card: (section: LibrarySection, item: StreamItem, reason: String)) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if !userStore.isFavourite(card.item, in: card.section) {
            userStore.toggleFavourite(card.item, in: card.section, playbackURLProvider: resolvePlaybackURL)
        }
        savedBannerText = "Saved \"\(TopShelfEntry.cleanDisplayTitle(card.item.name))\" to My List"
        withAnimation(.easeOut(duration: 0.18)) {
            dragOffset = CGSize(width: 420, height: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            dragOffset = .zero
            currentIndex += 1
        }
    }

    private func beamToAppleTV(_ card: (section: LibrarySection, item: StreamItem, reason: String), peer: NearbyProviderSync.Peer) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let urlStr = resolvePlaybackURL(card.item, card.section)?.absoluteString ?? ""
        let payload = HandoffPlaybackPayload(
            item: card.item,
            section: card.section,
            playbackURLString: urlStr,
            positionSeconds: 0,
            senderName: UIDevice.current.name,
            seriesTitle: nil,
            seasonNumber: nil,
            episodeNumber: nil,
            sentAt: .now
        )
        if lanSync.companionTVPeers.contains(where: { $0.name == peer.name }) {
            let cmd = CompanionCommand(action: .playItem, seconds: 0, payload: payload, senderName: UIDevice.current.name)
            lanSync.sendCompanionCommand(cmd, to: peer)
            dismiss()
            onSentToTV()
        } else {
            lanSync.sendHandoff(payload, to: peer) { _ in
                dismiss()
                onSentToTV()
            }
        }
    }
}
#endif

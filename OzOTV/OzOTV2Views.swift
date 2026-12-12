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

        var req = URLRequest(url: url, timeoutInterval: 6)
        req.cachePolicy = .returnCacheDataElseLoad
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        let extracted: (r: Double, g: Double, b: Double)? = await Task.detached(priority: .utility) {
            Self.extractDominantRGB(from: data)
        }.value
        guard let rgb = extracted else { return nil }
        let color = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        if cache.count > 120 { cache.removeAll(keepingCapacity: true) }
        cache[key] = color
        return color
    }

    private nonisolated static func extractDominantRGB(from data: Data) -> (r: Double, g: Double, b: Double)? {
        guard let uiImage = UIImage(data: data), let cgImage = uiImage.cgImage else { return nil }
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
                .font(.system(size: compact ? 24 : 38, weight: .bold))
                .foregroundStyle(accent.opacity(0.92))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(compact ? 10 : 16)

            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                Text(hub.title)
                    .font(.system(size: compact ? 14 : 23, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: compact ? 11 : 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            }
            .padding(compact ? 11 : 18)
        }
        .frame(width: compact ? 136 : 250, height: compact ? 78 : 132)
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
                            .font(.system(size: 24, weight: .semibold))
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
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(accent)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 12) {
                                Text(match.hub.title)
                                    .font(.system(size: 40, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(L10n.format("{1} titles", filteredItems.count.formatted(), language: lang))
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(accent.opacity(0.16), in: Capsule())
                            }

                            if let featured {
                                HStack(spacing: 10) {
                                    Text(TopShelfEntry.cleanDisplayTitle(featured.item.name))
                                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.90))
                                        .lineLimit(1)
                                    if let year = TopShelfEntry.inferReleaseYear(from: featured.item.name) {
                                        Text("· \(String(year))")
                                            .font(.system(size: 18, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.68))
                                    }
                                    if let rating = TopShelfEntry.formatRating(featured.item.rating) {
                                        Text("· ★ \(rating)")
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundStyle(.yellow)
                                    }
                                    if let quality = TopShelfEntry.inferQualityTags(from: featured.item.name).first {
                                        Text(quality)
                                            .font(.system(size: 13, weight: .heavy))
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
                                                .font(.system(size: 14, weight: .heavy, design: .rounded))
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(accent, in: Capsule())
                                                .padding(10)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if let ratingText {
                                            Text("★ \(ratingText)")
                                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                                .foregroundStyle(.yellow)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(.black.opacity(0.76), in: Capsule())
                                                .padding(10)
                                        }
                                    }

                                    Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.94))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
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
                .font(.system(size: 19, weight: .bold, design: .rounded))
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

    func makeBody(configuration: Configuration) -> some View {
        BodyView(
            configuration: configuration,
            cornerRadius: cornerRadius,
            focusScale: focusScale,
            fillOnFocus: fillOnFocus
        )
    }

    private struct BodyView: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: Configuration
        let cornerRadius: CGFloat
        let focusScale: CGFloat
        let fillOnFocus: Bool

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fillOnFocus && isFocused ? Color.white.opacity(0.09) : Color.clear)
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(isFocused ? Color.white.opacity(0.95) : Color.clear, lineWidth: 3.5)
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
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 42, height: 42)
                .background(Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(OzPillButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

enum OzTVModalPresentationStyle {
    case fullScreen
    case inspector(width: CGFloat = 600)
    case dialog(width: CGFloat = 620)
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
                        headerBar(titleSize: 28, subtitleSize: 16)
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
                        headerBar(titleSize: 24, subtitleSize: 15)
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
                        headerBar(titleSize: 25, subtitleSize: 15)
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
    let isKidsProfile: Bool
    let badgeCountMyStuff: Int
    var showSmartRecommendations: Bool = false
    let onSelect: (TVSidebarDestination) -> Void
    var onMoveDown: (() -> Void)? = nil

    @FocusState private var focusedItem: TVSidebarDestination?
    @Namespace private var navFocusScope

    private var mainTabs: [TVSidebarDestination] {
        if showSmartRecommendations {
            return [.search, .home, .discover, .liveTV, .movies, .series, .myStuff, .playSomething]
        }
        return [.search, .home, .liveTV, .movies, .series, .myStuff]
    }

    var body: some View {
        let barHasFocus = focusedItem != nil
        HStack(spacing: 14) {
            // Frameless sleek brand mark (saves width in Arabic / German / French)
            HStack(spacing: 8) {
                Image(systemName: "sparkles.tv.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(theme.accent)
                Text("OzOTV")
                    .font(.system(size: 23, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.65), radius: 8, y: 2)

            Spacer(minLength: 8)

            // Center Floating Glass Pill
            HStack(spacing: 6) {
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
                        HStack(spacing: 6) {
                            if item == .search || item == .playSomething {
                                Image(systemName: item == .playSomething ? "dice.fill" : item.icon)
                                    .font(.system(size: 17, weight: .bold))
                            }
                            if item != .search {
                                Text(item == .playSomething ? L10n.t("Tonight", language: lang) : L10n.t(item.title, language: lang))
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.84)
                            }
                            if item == .myStuff && badgeCountMyStuff > 0 {
                                Text("\(badgeCountMyStuff)")
                                    .font(.system(size: 13, weight: .heavy).monospacedDigit())
                                    .foregroundStyle(isFocused ? .white : .black)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background((isFocused ? Color.black.opacity(0.76) : theme.accent), in: Capsule())
                            }
                        }
                        .foregroundStyle(
                            isFocused ? .black : (isSelected ? theme.accent : .white.opacity(0.88))
                        )
                        .padding(.horizontal, item == .search ? 14 : 15)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(
                                    isFocused
                                        ? Color.white
                                        : (isSelected ? theme.accent.opacity(0.18) : Color.clear)
                                )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected && !isFocused ? theme.accent.opacity(0.48) : Color.clear, lineWidth: 1.4)
                        )
                        .animation(.easeOut(duration: 0.12), value: isFocused)
                    }
                    .buttonStyle(OzPillButtonStyle(drawsFocusRing: false))
                    .focused($focusedItem, equals: item)
                    .prefersDefaultFocus(isSelected, in: navFocusScope)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color(red: 0.05, green: 0.07, blue: 0.12).opacity(barHasFocus ? 0.92 : 0.72))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(barHasFocus ? 0.20 : 0.11), lineWidth: 1.1)
                    )
            )
            .shadow(color: .black.opacity(0.42), radius: 16, y: 6)

            Spacer(minLength: 8)

            // Right Cluster: Profile Chip + Settings Gear
            HStack(spacing: 10) {
                let profileFocused = focusedItem == .profiles
                Button {
                    onSelect(.profiles)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isKidsProfile ? "figure.and.child.holdinghands" : "person.crop.circle.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(profileFocused ? .black : (isKidsProfile ? .orange : theme.accent))
                        Text(activeProfileName)
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(profileFocused ? .black : .white)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .background(
                        Capsule()
                            .fill(profileFocused ? Color.white : Color.black.opacity(0.50))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(isKidsProfile ? Color.orange.opacity(0.55) : Color.white.opacity(0.14), lineWidth: 1.1)
                    )
                    .animation(.easeOut(duration: 0.12), value: profileFocused)
                }
                .buttonStyle(OzPillButtonStyle(drawsFocusRing: false))
                .focused($focusedItem, equals: .profiles)

                let settingsFocused = focusedItem == .settings
                let settingsSelected = activeDestination == .settings
                Button {
                    onSelect(.settings)
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(settingsFocused ? .black : (settingsSelected ? theme.accent : .white.opacity(0.88)))
                        .frame(width: 42, height: 42)
                        .background(
                            Circle()
                                .fill(settingsFocused ? Color.white : Color.black.opacity(0.50))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1.1)
                        )
                        .animation(.easeOut(duration: 0.12), value: settingsFocused)
                }
                .buttonStyle(OzPillButtonStyle(drawsFocusRing: false))
                .focused($focusedItem, equals: .settings)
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
        .onChange(of: focusedItem) { oldValue, newValue in
            // Whenever focus enters the top nav bar from page content below, land on the active page's tab.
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
                focusedItem = nil
                onMoveDown?()
            }
        }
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
                        contentMode: .fill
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
                    // Top scrim so Floating Glass Nav Bar always pops cleanly
                    LinearGradient(
                        colors: [
                            Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.84),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
                .overlay(
                    LinearGradient(
                        colors: [
                            Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.95),
                            Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.60),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay(
                    LinearGradient(
                        colors: [.clear, Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.48), Color(red: 0.035, green: 0.045, blue: 0.075)],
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

                HStack(alignment: .bottom, spacing: 26) {
                    if richDetailsMode {
                        OzResilientImage(
                            urls: [focused.item.artwork, details?.artwork, focused.item.backdrop],
                            contentMode: .fill,
                            fallbackTitle: focused.item.name,
                            allowIMDbRescue: focused.section != .live
                        ) {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                                .overlay(
                                    Image(systemName: focused.section.icon)
                                        .font(.system(size: 36, weight: .light))
                                        .foregroundStyle(.white.opacity(0.65))
                                )
                        }
                        .frame(width: 146, height: 214)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
                    }

                    VStack(alignment: .leading, spacing: richDetailsMode ? 8 : 10) {
                        HStack(spacing: 10) {
                            Text(focused.section.localizedName(in: lang).uppercased())
                                .font(.system(size: 14, weight: .heavy, design: .rounded))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4)
                                .background(theme.accent, in: Capsule())

                            if let matchPct {
                                Text("\(matchPct)% \(L10n.t("Match", language: lang))")
                                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                                    .foregroundStyle(Color(red: 0.24, green: 0.94, blue: 0.56))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.52), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color(red: 0.24, green: 0.94, blue: 0.56).opacity(0.45), lineWidth: 1))
                            }

                            if focused.hasNewEpisode {
                                Text(L10n.t("NEW EPISODE", language: lang))
                                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 4)
                                    .background(Color.green, in: Capsule())
                            }

                            if let year = details?.releaseYear
                                ?? focused.item.releaseYear.map(String.init)
                                ?? TopShelfEntry.inferReleaseYear(from: focused.item.name).map(String.init) {
                                Text(year)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                            }

                            if let rating = cleanedRating {
                                Text("★ \(rating)")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(.yellow)
                            }

                            if let ageCert = details?.parentsGuide?.ageRating, !ageCert.isEmpty {
                                Text(ageCert)
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.45), lineWidth: 1))
                            }

                            if let dur = details?.duration, !dur.isEmpty {
                                Text(dur)
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.80))
                            }

                            if richDetailsMode, let countryLabel, !countryLabel.isEmpty {
                                Text(countryLabel)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(1)
                            }

                            if let endsAt {
                                Label("\(L10n.t("Ends", language: lang)) \(endsAt)", systemImage: "clock")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.13), in: Capsule())
                            }

                            ForEach(TopShelfEntry.inferQualityTags(from: focused.item.name).prefix(2), id: \.self) { tag in
                                Text(tag)
                                    .font(.system(size: 14, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(.white.opacity(0.18), in: Capsule())
                            }

                            if focused.sourceCount > 1 {
                                Text("\(focused.sourceCount) \(L10n.t("Sources", language: lang))")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(theme.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(theme.accent.opacity(0.18), in: Capsule())
                            }
                        }

                        Text(details?.title ?? TopShelfEntry.cleanDisplayTitle(focused.item.name))
                            .font(.system(size: richDetailsMode ? 40 : 44, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.55), radius: 8, y: 3)

                        if richDetailsMode, let genreLabel, !genreLabel.isEmpty {
                            Text(genreLabel)
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundStyle(theme.accent.opacity(0.95))
                                .lineLimit(1)
                        }

                        if let plot = details?.plot, !plot.isEmpty {
                            Text(plot)
                                .font(.system(size: richDetailsMode ? 20 : 21, weight: .regular))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(richDetailsMode ? 3 : 2)
                                .frame(maxWidth: richDetailsMode ? 1140 : 1040, alignment: .leading)
                        } else if let subtitle = focused.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(2)
                        }

                        if richDetailsMode || !compact {
                            let directorText = details?.director?.trimmingCharacters(in: .whitespacesAndNewlines)
                            let castList = details?.cast?
                                .split(separator: ",")
                                .prefix(4)
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty }
                                .joined(separator: " · ")
                            let creditsLine: String? = {
                                var parts: [String] = []
                                if richDetailsMode, let directorText, !directorText.isEmpty {
                                    parts.append("\(L10n.t("Director", language: lang)): \(directorText)")
                                }
                                if let castList, !castList.isEmpty {
                                    parts.append(castList)
                                }
                                return parts.isEmpty ? nil : parts.joined(separator: "   •   ")
                            }()
                            if let creditsLine {
                                Text(creditsLine)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .lineLimit(1)
                            }
                        }

                        if let prog = focused.progress, prog > 0.02, prog < 0.96 {
                            ProgressView(value: prog)
                                .tint(theme.accent)
                                .frame(maxWidth: 440)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 54)
                .padding(.bottom, compact && !richDetailsMode ? 14 : 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 18) {
                    Image(systemName: "sparkles.tv.fill")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(theme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("OzOTV")
                            .font(.system(size: 38, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                        Text(L10n.t("Select a category or title to inspect details and start watching.", language: lang))
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .padding(.horizontal, 54)
                .padding(.bottom, 22)
            }
        }
        .frame(height: richDetailsMode ? 355 : (compact ? 255 : 335))
        .clipped()
        .animation(.easeInOut(duration: 0.22), value: compact)
        .onChange(of: focused?.item.id) { _, _ in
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
        let remainingMins = OzMatchAndClockEngine.remainingMinutesLabel(
            durationSeconds: entry.durationSeconds,
            progress: entry.progress,
            runtimeMinutes: nil
        )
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
            .frame(width: 384, height: 216)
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
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(theme.accent, in: Capsule())
                    Spacer()
                    if isFavourite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 16, weight: .bold))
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
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            Text(entry.subtitle)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)
                            if let remainingMins {
                                Text("· \(remainingMins)")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(theme.accent)
                            }
                            if let endsAt {
                                Text("· \(L10n.t("Ends", language: lang)) \(endsAt)")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.64))
                            }
                        }
                        .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 34, weight: .semibold))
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
        .frame(width: 384, height: 216)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// OzOTV 3.0 Netflix / Max Sculpted "Top 10" Ranked Poster Card.
struct TVTopTenCard: View {
    @Environment(\.ozTheme) private var theme
    let entry: TopTenEntry
    let isFavourite: Bool

    var body: some View {
        let ratingText = TopShelfEntry.formatRating(entry.item.rating)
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
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.white.opacity(0.7))
                    )
                }
                .frame(width: 192, height: 278)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )

                HStack(spacing: 5) {
                    if let ratingText {
                        Text("★ \(ratingText)")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.yellow)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.76), in: Capsule())
                    }
                    if isFavourite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.pink)
                            .padding(6)
                            .background(.black.opacity(0.70), in: Circle())
                    }
                }
                .padding(9)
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
                            .font(.system(size: 18, weight: .bold))
                        Text(L10n.t("Another Pick", language: lang))
                            .font(.system(size: 18, weight: .bold, design: .rounded))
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
                                .font(.system(size: 16, weight: .bold))
                            Text(L10n.t(vibe.title, language: lang))
                                .font(.system(size: 18, weight: .bold, design: .rounded))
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
                        .font(.system(size: 16, weight: .medium, design: .rounded))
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
    let onUnlockHiddenCategories: () -> Void
    let onSelectItem: (LibrarySection, StreamItem, [StreamItem]) -> Void
    let onToggleFavourite: (StreamItem, LibrarySection) -> Void
    let onToggleWatchLater: (StreamItem, LibrarySection) -> Void
    var onMarkAlreadyWatched: ((StreamItem, LibrarySection) -> Void)? = nil
    var onDismissRecommendation: ((StreamItem, LibrarySection) -> Void)? = nil

    @State private var folderSortOrder: CategorySortOrder = .provider
    @State private var focusedStage: FocusedStageItem?
    @State private var stageDebounceTask: Task<Void, Never>?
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
            let groups = store.stackedGroups(in: section, categoryID: folderID)
            let unwatched = store.filteredUnwatchedGroups(groups, in: section, tasteProfile: userStore.tasteProfile)
            return folderSortOrder.sort(unwatched)
        }()

        VStack(spacing: 0) {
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
    }

    @ViewBuilder
    private func inlineCategoriesBrowsePane(folderItems: [StreamItem]) -> some View {
        if let folderID = selectedFolderID {
            let folderName = (store.categories[section] ?? []).first(where: { $0.id == folderID })?.name ?? t("Categories")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Button {
                        selectedFolderID = nil
                    } label: {
                        Label(t("Categories"), systemImage: "chevron.left")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())

                    Text(folderName)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(tf("{1} titles", folderItems.count.formatted()))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(theme.accent.opacity(0.15), in: Capsule())

                    Spacer()

                    Button {
                        folderSortOrder = folderSortOrder.next()
                    } label: {
                        Label(t(folderSortOrder.rawValue), systemImage: folderSortOrder.icon)
                            .font(.system(size: 17, weight: .bold, design: .rounded))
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
                            .font(.system(size: 36))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(t("This category is empty"))
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 215, maximum: 255), spacing: 26)],
                                spacing: 30
                            ) {
                                ForEach(folderItems) { item in
                                    storefrontPosterButton(item: item, queue: folderItems, focusKey: "cat-\(item.id)")
                                        .id("mitem-\(item.id)")
                                }
                            }
                            .padding(.horizontal, 54)
                            .padding(.vertical, 18)
                        }
                        .onAppear {
                            let targetID = lastFocusedItemID.flatMap { saved in
                                folderItems.contains(where: { $0.id == saved }) ? saved : nil
                            } ?? folderItems.first?.id
                            if let targetID {
                                DispatchQueue.main.async {
                                    proxy.scrollTo("mitem-\(targetID)", anchor: .center)
                                    if autoFocusOnAppear {
                                        focusedCardKey = "cat-\(targetID)"
                                    }
                                }
                            }
                        }
                        .onChange(of: focusTrigger) { _, _ in
                            let targetID = lastFocusedItemID.flatMap { saved in
                                folderItems.contains(where: { $0.id == saved }) ? saved : nil
                            } ?? folderItems.first?.id
                            if let targetID {
                                proxy.scrollTo("mitem-\(targetID)", anchor: .center)
                                focusedCardKey = "cat-\(targetID)"
                            }
                        }
                    }
                    .focusSection()
                }
            }
        } else {
            let allCats = store.categories[section] ?? []
            let hiddenCount = allCats.filter { userStore.isCategoryHidden($0.id, in: section) }.count
            let categories = visibleCategories
            let previews = store.categoryPreviews[section] ?? [:]

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 14) {
                            Text(t("Categories"))
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(tf("{1} categories", categories.count.formatted()))
                                .font(.system(size: 16, weight: .semibold))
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
                                    .font(.system(size: 17, weight: .bold, design: .rounded))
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

                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 3),
                            spacing: 20
                        ) {
                            ForEach(categories) { category in
                                let preview = previews[category.id]
                                let count = preview?.itemCount ?? 0
                                let isPinned = userStore.isPinnedCategory(category.id, in: section)
                                let isHidden = userStore.isCategoryHidden(category.id, in: section)
                                Button {
                                    lastFocusedFolderID = category.id
                                    lastFocusedItemID = nil
                                    selectedFolderID = category.id
                                } label: {
                                    HStack(spacing: 16) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.white.opacity(0.08))
                                            OzResilientImage(urls: [preview?.artworkURLs.first], contentMode: .fill) {
                                                Image(systemName: isHidden ? "eye.slash.fill" : section.icon)
                                                    .font(.system(size: 22, weight: .semibold))
                                                    .foregroundStyle(isHidden ? .orange : theme.accent)
                                            }
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                        .frame(width: 66, height: 82)

                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(isPinned ? "📌 \(category.name)" : category.name)
                                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                            Text(isHidden ? tf("Hidden · {1} titles", count.formatted()) : tf("{1} titles", count.formatted()))
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundStyle(isHidden ? .orange : .white.opacity(0.58))
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(.white.opacity(0.45))
                                    }
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .fill(Color.white.opacity(isHidden ? 0.04 : 0.07))
                                    )
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.03, fillOnFocus: true))
                                .focused($focusedFolderID, equals: category.id)
                                .id("mfolder-\(category.id)")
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
                        }
                        .padding(.horizontal, 54)
                        .padding(.vertical, 12)
                    }
                }
                .onAppear {
                    let target = lastFocusedFolderID.flatMap { saved in
                        categories.contains(where: { $0.id == saved }) ? saved : nil
                    } ?? categories.first?.id
                    if let target {
                        DispatchQueue.main.async {
                            proxy.scrollTo("mfolder-\(target)", anchor: .center)
                            if autoFocusOnAppear {
                                focusedFolderID = target
                            }
                        }
                    }
                }
                .onChange(of: focusTrigger) { _, _ in
                    let target = lastFocusedFolderID.flatMap { saved in
                        categories.contains(where: { $0.id == saved }) ? saved : nil
                    } ?? categories.first?.id
                    if let target {
                        proxy.scrollTo("mfolder-\(target)", anchor: .center)
                        focusedFolderID = target
                    }
                }
            }
            .focusSection()
        }
    }

    @ViewBuilder
    private func storefrontPosterButton(item: StreamItem, queue: [StreamItem], focusKey: String) -> some View {
        let fav = userStore.isFavourite(item, in: section)
        let saved = userStore.isWatchLater(item, in: section)
        let ratingText = TopShelfEntry.formatRating(item.rating)
        let quality = TopShelfEntry.inferQualityTags(from: item.name).first
        let prog = userStore.historyEntry(for: item.id, in: section)?.progress

        Button {
            lastFocusedItemID = item.id
            onSelectItem(section, item, queue)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    OzResilientImage(
                        urls: [item.artwork, item.backdrop],
                        contentMode: .fill,
                        fallbackTitle: item.name,
                        allowIMDbRescue: section != .live
                    ) {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(theme.primaryIdle)
                            .overlay(
                                Image(systemName: section.icon)
                                    .font(.system(size: 42, weight: .light))
                                    .foregroundStyle(.white.opacity(0.7))
                            )
                    }
                    .frame(height: 272)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if let prog, prog > 0.02, prog < 0.96 {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.black.opacity(0.6))
                                Capsule().fill(theme.accent).frame(width: max(8, bar.size.width * prog))
                            }
                        }
                        .frame(height: 5)
                        .padding(10)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let quality {
                        Text(quality)
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.accent, in: Capsule())
                            .padding(9)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 5) {
                        if let ratingText {
                            Text("★ \(ratingText)")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(.yellow)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.76), in: Capsule())
                        }
                        if fav {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.pink)
                                .padding(6)
                                .background(.black.opacity(0.70), in: Circle())
                        }
                    }
                    .padding(9)
                }

                Text(TopShelfEntry.cleanDisplayTitle(item.name))
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
            }
        }
        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
        .focused($focusedCardKey, equals: focusKey)
        .contextMenu {
            Button {
                onToggleFavourite(item, section)
            } label: {
                Label(fav ? t("Remove from Favourites") : t("Add to Favourites"), systemImage: fav ? "heart.slash" : "heart")
            }
            Button {
                onToggleWatchLater(item, section)
            } label: {
                Label(saved ? t("Remove from Watch Later") : t("Watch Later"), systemImage: saved ? "bookmark.slash" : "bookmark")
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

/// OzOTV 3.0 Peacock × YouTube TV "Live Broadcast Desk" (live mini-canvas + EPG progress + Multi-View + smart channel surf).
private struct DeskLiveVideoSurface: UIViewRepresentable {
    let player: VLCMediaPlayer

    func makeUIView(context: Context) -> OzVLCAutoLayoutView {
        let view = OzVLCAutoLayoutView()
        player.drawable = view
        return view
    }

    func updateUIView(_ uiView: OzVLCAutoLayoutView, context: Context) {
        if player.drawable as? UIView !== uiView {
            player.drawable = uiView
        }
    }
}

struct TVLiveBroadcastDeskView: View {
    private enum PreviewAudioLevel: Int {
        case muted = 0
        case low = 25
        case full = 100

        func next() -> PreviewAudioLevel {
            switch self {
            case .muted: return .low
            case .low: return .full
            case .full: return .muted
            }
        }

        var icon: String {
            switch self {
            case .muted: return "speaker.slash.fill"
            case .low: return "speaker.wave.1.fill"
            case .full: return "speaker.wave.2.fill"
            }
        }

        var badgeText: String {
            switch self {
            case .muted: return "LIVE · MUTED"
            case .low: return "LIVE · LOW VOL"
            case .full: return "LIVE · AUDIO ON"
            }
        }
    }

    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let store: IPTVStore
    let userStore: UserLibraryStore
    let credentials: ProviderCredentials
    let appSettings: AppSettings
    let isLowDataActive: Bool
    @Binding var selectedFolderID: String?
    @Binding var showHiddenCategories: Bool
    @Binding var selectedPillID: String
    @Binding var lastFocusedFolderID: String?
    @Binding var lastFocusedChannelID: String?
    var focusTrigger: Int = 0
    var autoFocusOnAppear: Bool = true
    let resolvePlaybackURL: (StreamItem) -> URL?
    let onPlayFullscreen: (StreamItem, [StreamItem]) -> Void
    let onOpenMultiView: ([StreamItem]) -> Void
    let onOpenTVGuide: () -> Void
    let onOpenCustomLists: () -> Void
    let onUnlockHiddenCategories: () -> Void
    let onToggleFavourite: (StreamItem) -> Void
    var onSelectVODMovie: ((StreamItem) -> Void)? = nil

    @State private var previewPlayer = VLCMediaPlayer()
    @State private var activeChannelID: String?
    @State private var isPreviewPlaying = false
    @State private var previewAudioLevel: PreviewAudioLevel = .muted
    @State private var previewStartedWithNoAudio = true
    @State private var previewReloadToken = 0
    @State private var lastLoadedStageID: String?
    @State private var activeEPG: [EPGProgram] = []
    @State private var rowEPGCache: [String: EPGNowNext] = [:]
    @State private var overridingChannel: StreamItem?
    @FocusState private var focusedChannelID: String?
    @FocusState private var focusedFolderID: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private func tf(_ key: String, _ args: String...) -> String {
        var text = t(key)
        for (idx, arg) in args.enumerated() {
            text = text.replacingOccurrences(of: "{\(idx + 1)}", with: arg)
        }
        return text
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private var pills: [LiveDeskPill] {
        LiveBroadcastDeskEngine.buildPills(
            allLive: store.items[.live] ?? [],
            liveCategories: store.categories[.live] ?? [],
            favourites: userStore.favourites,
            customLists: userStore.customChannelLists,
            recentChannelIDs: userStore.lastChannelRecall.recentChannelIDs,
            lastChannelID: userStore.lastChannelRecall.currentChannelID,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids
        )
    }

    private var visibleLiveCategories: [ProviderCategory] {
        LiveBroadcastDeskEngine.visibleCategories(
            from: store.categories[.live] ?? [],
            allLive: store.items[.live] ?? [],
            pinnedCategoryKeys: userStore.pinnedCategoryKeys,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            includeHidden: showHiddenCategories,
            kidsMode: userStore.activeProfile.isKids
        )
    }

    private func channelsForPill(_ pill: LiveDeskPill) -> [StreamItem] {
        if pill.kind == .categories, let folderID = selectedFolderID {
            return LiveBroadcastDeskEngine.channelsInCategory(
                folderID,
                allLive: store.items(in: .live, categoryID: folderID),
                liveCategories: store.categories[.live] ?? [],
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                includeHidden: showHiddenCategories,
                kidsMode: userStore.activeProfile.isKids
            )
        }
        return LiveBroadcastDeskEngine.channels(
            for: pill,
            allLive: store.items[.live] ?? [],
            liveCategories: store.categories[.live] ?? [],
            favourites: userStore.favourites,
            customLists: userStore.customChannelLists,
            recentChannelIDs: userStore.lastChannelRecall.recentChannelIDs,
            lastChannelID: userStore.lastChannelRecall.currentChannelID,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
    }

    private func stopPreview() {
        isPreviewPlaying = false
        previewPlayer.stop()
        previewPlayer.media = nil
    }

    private func applyPreviewAudioLevel(_ level: PreviewAudioLevel) {
        previewPlayer.audio?.passthrough = false
        switch level {
        case .muted:
            previewPlayer.equalizer = nil
            previewPlayer.audio?.isMuted = true
            previewPlayer.audio?.volume = 0
        case .low:
            // tvOS audiounit_ios ignores player.audio.volume over HDMI/AirPlay; apply true -22 dB DSP attenuation via VLCAudioEqualizer
            let eq = VLCAudioEqualizer()
            eq.preAmplification = -18.0
            for band in eq.bands {
                band.amplification = -4.0
            }
            previewPlayer.equalizer = eq
            previewPlayer.audio?.isMuted = false
            previewPlayer.audio?.volume = 25
        case .full:
            previewPlayer.equalizer = nil
            previewPlayer.audio?.isMuted = false
            previewPlayer.audio?.volume = 100
        }
    }

    var body: some View {
        let deskPills = pills
        let currentPill = deskPills.first(where: { $0.id == selectedPillID }) ?? deskPills[0]
        let channels = channelsForPill(currentPill)
        let stageChannel: StreamItem? = {
            if let preferred = activeChannelID,
               let direct = channels.first(where: { $0.id == preferred }) ?? store.item(withID: preferred, in: .live) {
                return direct
            }
            return LiveBroadcastDeskEngine.stageChannel(
                preferredID: activeChannelID,
                allLive: store.items[.live] ?? [],
                liveCategories: store.categories[.live] ?? [],
                favourites: userStore.favourites,
                lastChannelID: userStore.lastChannelRecall.currentChannelID,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                includeHidden: showHiddenCategories,
                kidsMode: userStore.activeProfile.isKids
            )
        }()
        let stagePrograms = !activeEPG.isEmpty ? activeEPG : (stageChannel.flatMap { store.xmltvPrograms(for: $0) } ?? [])
        let nowNext = EPGNowNext.resolve(from: stagePrograms, at: .now)
        let fullscreenQueue = channels.contains(where: { $0.id == stageChannel?.id }) ? channels : (stageChannel.map { [$0] } ?? [])

        VStack(spacing: 16) {
            // Upper Live Broadcast Stage (stays active across all tabs & inline Categories)
            if let stageChannel {
                HStack(alignment: .center, spacing: 32) {
                    // Live Video Mini-Canvas (slim 480x270 so 2.5+ rows of channels/categories show below!)
                    Button {
                        stopPreview()
                        onPlayFullscreen(stageChannel, fullscreenQueue)
                    } label: {
                        ZStack(alignment: .topLeading) {
                            if appSettings.livePreviewEnabled && !isLowDataActive {
                                DeskLiveVideoSurface(player: previewPlayer)
                                    .frame(width: 480, height: 270)
                            } else {
                                Color.black.frame(width: 480, height: 270)
                            }

                            if !isPreviewPlaying {
                                ZStack {
                                    Color.black.opacity(0.76)
                                    VStack(spacing: 10) {
                                        OzResilientImage(urls: [stageChannel.artwork], contentMode: .fit) {
                                            Image(systemName: "dot.radiowaves.left.and.right")
                                                .font(.system(size: 40))
                                                .foregroundStyle(theme.accent)
                                        }
                                        .frame(width: 120, height: 72)
                                        Text(appSettings.livePreviewEnabled && !isLowDataActive ? t("Tuning live broadcast…") : t("Click to Watch Live"))
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.75))
                                    }
                                }
                                .frame(width: 480, height: 270)
                            }

                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 9, height: 9)
                                Text(previewAudioLevel.badgeText)
                                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.72), in: Capsule())
                            .padding(12)
                        }
                        .frame(width: 480, height: 270)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(OzCardButtonStyle(cornerRadius: 20, focusScale: 1.03))

                    // Right Broadcast Cockpit Info & Quick Actions
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            if let catName = store.categoryName(for: stageChannel, in: .live) {
                                Text(catName.uppercased())
                                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 4)
                                    .background(theme.accent, in: Capsule())
                                    .lineLimit(1)
                            }
                            ForEach(TopShelfEntry.inferQualityTags(from: stageChannel.name).prefix(2), id: \.self) { tag in
                                Text(tag)
                                    .font(.system(size: 13, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(.white.opacity(0.16), in: Capsule())
                            }
                        }

                        Text(stageChannel.name)
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if let current = nowNext.current {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    Text(t("ON NOW"))
                                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3)
                                        .background(Color.green, in: Capsule())
                                    Text(current.title)
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text("\(Self.timeFormatter.string(from: current.start))–\(Self.timeFormatter.string(from: current.end))")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.65))
                                }
                                ProgressView(value: current.progress(at: .now))
                                    .tint(theme.accent)
                                    .frame(maxWidth: 520)
                                if let next = nowNext.next {
                                    Text("\(t("UP NEXT")): \(next.title) (\(Self.timeFormatter.string(from: next.start)))")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.68))
                                        .lineLimit(1)
                                }
                            }
                        } else {
                            Text(t("Live broadcast ready · Select any channel below to preview or watch full-screen."))
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(2)
                        }

                        HStack(spacing: 12) {
                            Button {
                                stopPreview()
                                onPlayFullscreen(stageChannel, fullscreenQueue)
                            } label: {
                                Label(t("Watch Fullscreen"), systemImage: "play.fill")
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 22)
                                    .padding(.vertical, 12)
                                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))

                            if let onSelectVODMovie,
                               let current = nowNext.current,
                               let vodHit = store.matchingVODMovie(
                                    for: current,
                                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                                    kidsMode: userStore.activeProfile.isKids
                                ) {
                                Button {
                                    stopPreview()
                                    onSelectVODMovie(vodHit)
                                } label: {
                                    Label("On-Demand", systemImage: "film.fill")
                                        .font(.system(size: 19, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 12)
                                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))
                            }

                            Button {
                                let nextLevel = previewAudioLevel.next()
                                previewAudioLevel = nextLevel
                                if nextLevel == .muted {
                                    applyPreviewAudioLevel(.muted)
                                } else if previewStartedWithNoAudio {
                                    previewReloadToken &+= 1
                                } else {
                                    applyPreviewAudioLevel(nextLevel)
                                }
                            } label: {
                                Image(systemName: previewAudioLevel.icon)
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))

                            Button {
                                stopPreview()
                                onOpenMultiView([stageChannel])
                            } label: {
                                Label(t("Multi-View"), systemImage: "rectangle.split.2x2")
                                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))

                            Button {
                                stopPreview()
                                onOpenTVGuide()
                            } label: {
                                Label(t("TV Guide"), systemImage: "calendar.day.timeline.left")
                                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))

                            Button {
                                stopPreview()
                                onOpenCustomLists()
                            } label: {
                                Image(systemName: "list.star")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 54)
                .padding(.top, 80) // Room for Floating Glass Nav Bar
                .focusSection()
            }

            // Middle Clean Filter Bar: Recently Played · Favourites · Categories · (Custom Lists) (Search lives in Floating Glass Nav Bar)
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
                                    .font(.system(size: 16, weight: .bold))
                                Text(t(pill.title))
                                    .font(.system(size: 19, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(isSelected ? .black : .white.opacity(0.90))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(isSelected ? theme.accent : Color.white.opacity(0.09)))
                        }
                        .buttonStyle(OzPillButtonStyle())
                    }
                }
                .padding(.horizontal, 54)
                .padding(.vertical, 8)
            }
            .scrollClipDisabled()
            .focusSection()

            // Lower Browse Pane (only lower pane swaps between Favourites, inline Categories/Folders, and Channels)
            lowerBrowsePane(pill: currentPill, channels: channels, stageChannel: stageChannel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            previewAudioLevel = appSettings.livePreviewMuted ? .muted : .low
            if activeChannelID == nil, let initial = stageChannel {
                activeChannelID = initial.id
            }
            store.ensureSmartEPGReady(
                credentials: credentials,
                preferredLanguages: userStore.tasteProfile.contentLanguages
            )
        }
        .onChange(of: stageChannel?.id) { _, newStageID in
            if activeChannelID == nil, let newStageID {
                activeChannelID = newStageID
            }
        }
        .fullScreenCover(item: $overridingChannel) { target in
            EPGChannelOverrideSheet(
                channel: target,
                store: store,
                onApplied: {
                    if let matched = store.xmltvPrograms(for: target) {
                        rowEPGCache[target.id] = EPGNowNext.resolve(from: matched, at: .now)
                        if stageChannel?.id == target.id {
                            activeEPG = matched
                        }
                    } else {
                        rowEPGCache.removeValue(forKey: target.id)
                    }
                }
            )
            .environment(\.appLanguage, lang)
            .environment(\.ozTheme, theme)
        }
        .onChange(of: focusedChannelID) { _, newID in
            if let newID {
                activeChannelID = newID
                lastFocusedChannelID = newID
            }
        }
        .task(id: "\(stageChannel?.id ?? "")-\(previewReloadToken)") {
            stopPreview()
            guard let channel = stageChannel else {
                activeEPG = []
                lastLoadedStageID = nil
                return
            }
            let isChannelSwitch = channel.id != lastLoadedStageID
            if isChannelSwitch {
                activeEPG = []
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                lastLoadedStageID = channel.id
                let fetched = await store.fetchFullEPG(for: channel, credentials: credentials)
                guard !Task.isCancelled else { return }
                activeEPG = fetched
                rowEPGCache[channel.id] = EPGNowNext.resolve(from: fetched, at: .now)
            }

            guard appSettings.livePreviewEnabled && !isLowDataActive,
                  let url = resolvePlaybackURL(channel),
                  let media = VLCMedia(url: url) else { return }
            media.addOption(":network-caching=\(appSettings.liveCachingMs)")
            media.addOption(":live-caching=\(appSettings.liveCachingMs)")
            media.addOption(":spdif=0")
            let startMuted = previewAudioLevel == .muted
            previewStartedWithNoAudio = startMuted
            if startMuted {
                media.addOption(":no-audio")
            }
            previewPlayer.media = media
            applyPreviewAudioLevel(previewAudioLevel)
            previewPlayer.play()

            for _ in 0..<80 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                if previewPlayer.isPlaying {
                    applyPreviewAudioLevel(previewAudioLevel)
                    isPreviewPlaying = true
                    break
                }
            }
        }
        .onDisappear {
            stopPreview()
        }
    }

    @ViewBuilder
    private func lowerBrowsePane(pill: LiveDeskPill, channels: [StreamItem], stageChannel: StreamItem?) -> some View {
        if pill.kind == .categories {
            if let folderID = selectedFolderID {
                let folderName = (store.categories[.live] ?? []).first(where: { $0.id == folderID })?.name ?? t("Categories")
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        Button {
                            selectedFolderID = nil
                        } label: {
                            Label(t("Categories"), systemImage: "chevron.left")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(OzPillButtonStyle())

                        Text(folderName)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(tf("{1} titles", channels.count.formatted()))
                            .font(.system(size: 16, weight: .semibold))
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
                                .font(.system(size: 36))
                                .foregroundStyle(.white.opacity(0.45))
                            Text(t("This category is empty"))
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.75))
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        channelGridView(pill: pill, channels: channels, stageChannel: stageChannel)
                    }
                }
            } else if visibleLiveCategories.count <= 1 && !channels.isEmpty {
                channelGridView(pill: pill, channels: channels, stageChannel: stageChannel)
            } else {
                inlineCategoriesGridView()
            }
        } else {
            channelGridView(pill: pill, channels: channels, stageChannel: stageChannel)
        }
    }

    private func inlineCategoriesGridView() -> some View {
        let allLiveCategories = store.categories[.live] ?? []
        let hiddenCount = allLiveCategories.filter { userStore.isCategoryHidden($0.id, in: .live) }.count
        let categories = visibleLiveCategories
        let previews = store.categoryPreviews[.live] ?? [:]

        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    if !userStore.activeProfile.isKids && (hiddenCount > 0 || showHiddenCategories) {
                        HStack {
                            Spacer()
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
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.11), in: Capsule())
                            }
                            .buttonStyle(OzPillButtonStyle())
                        }
                        .padding(.horizontal, 54)
                    }

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 3),
                        spacing: 20
                    ) {
                        ForEach(categories) { category in
                            let preview = previews[category.id]
                            let count = preview?.itemCount ?? 0
                            let isPinned = userStore.isPinnedCategory(category.id, in: .live)
                            let isHidden = userStore.isCategoryHidden(category.id, in: .live)
                            Button {
                                lastFocusedFolderID = category.id
                                selectedFolderID = category.id
                            } label: {
                                HStack(spacing: 16) {
                                    ZStack {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.white.opacity(0.08))
                                            OzResilientImage(urls: [preview?.artworkURLs.first], contentMode: .fit) {
                                                Image(systemName: isHidden ? "eye.slash.fill" : "square.grid.2x2.fill")
                                                    .font(.system(size: 22, weight: .semibold))
                                                    .foregroundStyle(isHidden ? .orange : theme.accent)
                                            }
                                            .padding(8)
                                    }
                                    .frame(width: 76, height: 56)

                                    VStack(alignment: .leading, spacing: 4) {
                                            Text(isPinned ? "📌 \(category.name)" : category.name)
                                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(isHidden ? tf("Hidden · {1} titles", count.formatted()) : tf("{1} titles", count.formatted()))
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundStyle(isHidden ? .orange : .white.opacity(0.58))
                                                .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                    Image(systemName: "chevron.right")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(.white.opacity(0.45))
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 15)
                                .background(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .fill(Color.white.opacity(isHidden ? 0.04 : 0.07))
                                )
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.03, fillOnFocus: true))
                            .focused($focusedFolderID, equals: category.id)
                            .id("folder-\(category.id)")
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
                    }
                    .padding(.horizontal, 54)
                    .padding(.vertical, 14)
                }
            }
            .onChange(of: focusedFolderID) { _, newValue in
                if let newValue { lastFocusedFolderID = newValue }
            }
            .onAppear {
                if let restore = lastFocusedFolderID, categories.contains(where: { $0.id == restore }) {
                    DispatchQueue.main.async {
                        proxy.scrollTo("folder-\(restore)", anchor: .center)
                        if autoFocusOnAppear {
                            focusedFolderID = restore
                        }
                    }
                }
            }
            .onChange(of: focusTrigger) { _, _ in
                let target = lastFocusedFolderID.flatMap { saved in
                    categories.contains(where: { $0.id == saved }) ? saved : nil
                } ?? categories.first?.id
                if let target {
                    proxy.scrollTo("folder-\(target)", anchor: .center)
                    focusedFolderID = target
                }
            }
        }
        .focusSection()
    }

    private func channelGridView(pill: LiveDeskPill, channels: [StreamItem], stageChannel: StreamItem?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 3),
                    spacing: 20
                ) {
                    ForEach(Array(channels.enumerated()), id: \.element.id) { idx, channel in
                        let fav = userStore.isFavourite(channel, in: .live)
                        let isStage = stageChannel?.id == channel.id
                        let cachedNow = rowEPGCache[channel.id]?.current
                            ?? store.xmltvPrograms(for: channel).flatMap { EPGNowNext.resolve(from: $0, at: .now).current }
                        Button {
                            lastFocusedChannelID = channel.id
                            stopPreview()
                            onPlayFullscreen(channel, channels)
                        } label: {
                            HStack(spacing: 16) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.white.opacity(0.08))
                                    OzResilientImage(urls: [channel.artwork], contentMode: .fit) {
                                        Image(systemName: "dot.radiowaves.left.and.right")
                                                .font(.system(size: 24))
                                                .foregroundStyle(theme.accent)
                                    }
                                    .padding(8)
                                }
                                .frame(width: 82, height: 58)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(String(format: "CH %02d", idx + 1))
                                                .font(.system(size: 14, weight: .heavy, design: .monospaced))
                                                .foregroundStyle(isStage ? theme.accent : .white.opacity(0.50))
                                        if isStage {
                                                Circle().fill(Color.green).frame(width: 8, height: 8)
                                        }
                                    }
                                    Text(channel.name)
                                        .font(.system(size: 21, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    if let cachedNow {
                                        Text(cachedNow.title)
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundStyle(theme.accent.opacity(0.92))
                                                .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                if fav {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 18, weight: .bold))
                                        .foregroundStyle(.pink)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(isStage ? theme.accent.opacity(0.16) : Color.white.opacity(0.07))
                            )
                        }
                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.03, fillOnFocus: true))
                        .focused($focusedChannelID, equals: channel.id)
                        .id("ch-\(channel.id)")
                    .contextMenu {
                        Button {
                            onToggleFavourite(channel)
                        } label: {
                            Label(fav ? t("Remove from Favourites") : t("Add to Favourites"), systemImage: fav ? "heart.slash" : "heart")
                        }
                        Button {
                            stopPreview()
                            let pair = stageChannel != nil && stageChannel?.id != channel.id ? [stageChannel!, channel] : [channel]
                            onOpenMultiView(pair)
                        } label: {
                            Label(t("Multi-View"), systemImage: "rectangle.split.2x2")
                        }
                        Button {
                            stopPreview()
                            overridingChannel = channel
                        } label: {
                            Label("Match EPG Channel…", systemImage: "wand.and.stars")
                        }
                        if pill.kind == .recentlyPlayed {
                            Button(role: .destructive) {
                                userStore.removeRecentLiveChannel(channel.id)
                            } label: {
                                Label(t("Remove"), systemImage: "trash")
                            }
                        }
                    }
                }
                }
                .padding(.horizontal, 54)
                .padding(.vertical, 16)
            }
            .onAppear {
                let target = lastFocusedChannelID.flatMap { saved in
                    channels.contains(where: { $0.id == saved }) ? saved : nil
                } ?? channels.first?.id
                if let target {
                    DispatchQueue.main.async {
                        proxy.scrollTo("ch-\(target)", anchor: .center)
                        if autoFocusOnAppear {
                            focusedChannelID = target
                        }
                    }
                }
            }
            .onChange(of: focusTrigger) { _, _ in
                let target = lastFocusedChannelID.flatMap { saved in
                    channels.contains(where: { $0.id == saved }) ? saved : nil
                } ?? channels.first?.id
                if let target {
                    proxy.scrollTo("ch-\(target)", anchor: .center)
                    focusedChannelID = target
                }
            }
        }
        .focusSection()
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
                            .font(.system(size: 24))
                            .foregroundStyle(theme.accent)
                    }
                    .padding(6)
                }
                .frame(width: 78, height: 54)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(match.isAiringNow ? "LIVE NOW" : match.program.start.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(match.isAiringNow ? Color.green : theme.accent, in: Capsule())
                        if match.matchedVODMovie != nil {
                            Text("ON-DEMAND")
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(theme.accent.opacity(0.18), in: Capsule())
                        } else if !match.isAiringNow && hasAlert {
                            Image(systemName: "bell.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.yellow)
                        }
                    }
                    Text(match.channel.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.70))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Text(match.program.title)
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)

            if let sub = match.program.subtitle, !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.accent.opacity(0.92))
                    .lineLimit(1)
            } else {
                Text("\(match.program.start.formatted(date: .omitted, time: .shortened)) – \(match.program.end.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 15, weight: .medium))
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

// MARK: - OzOTV 3.0 Shared (tvOS + iOS): Apple TV+ "InSight" Pause Strip & Cross-Catalog Sheet

struct InSightPauseStrip: View {
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    let info: MediaInfoDetails?
    let endsAtText: String?
    var compact: Bool = false
    let onSelectPerson: (InSightPerson) -> Void

    var body: some View {
        let people = InSightEngine.extractPeople(from: info)
        if !people.isEmpty || endsAtText != nil || info?.parentsGuide?.ageRating != nil {
            VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                HStack(spacing: compact ? 8 : 12) {
                    Label("InSight", systemImage: "sparkles.rectangle.stack.fill")
                        .font(.system(size: compact ? 13 : 17, weight: .heavy, design: .rounded))
                        .foregroundStyle(theme.accent)

                    if let cert = info?.parentsGuide?.ageRating, !cert.isEmpty {
                        Text(cert)
                            .font(.system(size: compact ? 11 : 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.16), in: Capsule())
                    }

                    if let rating = info?.rating {
                        Text("★ \(rating)")
                            .font(.system(size: compact ? 12 : 16, weight: .bold))
                            .foregroundStyle(.yellow)
                    }

                    if let endsAtText {
                        Label("\(L10n.t("Ends", language: lang)) \(endsAtText)", systemImage: "clock")
                            .font(.system(size: compact ? 12 : 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer(minLength: 0)
                }

                if !people.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: compact ? 8 : 12) {
                            ForEach(people) { person in
                                Button {
                                    onSelectPerson(person)
                                } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: person.role == .director ? "megaphone.fill" : "person.fill")
                                            .font(.system(size: compact ? 11 : 14, weight: .bold))
                                            .foregroundStyle(person.role == .director ? .orange : theme.accent)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(person.name)
                                                .font(.system(size: compact ? 13 : 17, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(L10n.t(person.role.rawValue, language: lang))
                                                .font(.system(size: compact ? 10 : 12, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.62))
                                        }
                                    }
                                    .padding(.horizontal, compact ? 11 : 16)
                                    .padding(.vertical, compact ? 6 : 9)
                                    .background(Color.white.opacity(0.12), in: Capsule())
                                }
                                #if os(tvOS)
                                .buttonStyle(OzPillButtonStyle())
                                #else
                                .buttonStyle(.plain)
                                #endif
                            }
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 4)
                    }
                    .scrollClipDisabled()
                }
            }
            .padding(.horizontal, compact ? 14 : 22)
            .padding(.vertical, compact ? 10 : 14)
            .background(
                RoundedRectangle(cornerRadius: compact ? 16 : 22, style: .continuous)
                    .fill(Color.black.opacity(0.72))
                    .overlay(
                        RoundedRectangle(cornerRadius: compact ? 16 : 22, style: .continuous)
                            .strokeBorder(theme.accent.opacity(0.35), lineWidth: 1.2)
                    )
            )
        }
    }
}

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
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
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
                        .font(.system(size: 19, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else if displayedMatches.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "film.stack")
                        .font(.system(size: 44))
                        .foregroundStyle(.white.opacity(0.38))
                    Text("No other titles featuring \(person.name) were found in your library.")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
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
                                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(theme.accent, in: Capsule())
                                            .padding(10)
                                    }

                                    Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                        .font(.system(size: 19, weight: .bold, design: .rounded))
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
        if !userStore.isWatchLater(card.item, in: card.section) {
            userStore.toggleWatchLater(card.item, in: card.section, playbackURLProvider: resolvePlaybackURL)
        }
        savedBannerText = "Saved \"\(TopShelfEntry.cleanDisplayTitle(card.item.name))\" to Watch Later"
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

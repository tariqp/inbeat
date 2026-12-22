import SwiftUI

extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { UIColor(rgb: $0.userInterfaceStyle == .dark ? dark : light) })
    }
    static let page = pair(0xF3F3F1, 0x0B0B0C)
    static let card = pair(0xFFFFFF, 0x1D1D1E)
    static let inner = pair(0xF1F0ED, 0x2C2C2E)
    static let line = pair(0xE6E5E1, 0x333335)
    static let ink = pair(0x151515, 0xF5F5F3)
    static let onInk = pair(0xFFFFFF, 0x111111)
    static let muted = pair(0x62625F, 0xA9A9B0)
    /// Only for the live dot.
    static let heart = pair(0xE0455E, 0xF26A80)
    static let good = pair(0x1F6B43, 0x30D158)
    static let bad = pair(0xC23B2E, 0xFF6961)
    static let easy = pair(0x5F9FD8, 0x4DA3FF)
    static let steady = pair(0x2F9A5C, 0x30D158)
    static let hard = pair(0xE9632B, 0xFF9F0A)
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// A scrolling page with a light title.
struct Page<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let title {
                    Text(title).font(.largeTitle.weight(.light)).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
                }
                content
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.ink)
        .background(Color.page)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Rows in one card, with lines between them.
struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.muted).padding(.horizontal, 4) }
            VStack(spacing: 0) { content }
                .padding(.horizontal, 16)
                .background(Color.card, in: .rect(cornerRadius: 20))
        }
    }
}

struct Line: View {
    var body: some View { Color.line.frame(height: 1) }
}

struct Row<Trailing: View>: View {
    var icon: String?
    /// A picture from the asset catalog, instead of an icon.
    var image: String?
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if icon != nil || image != nil {
                Group {
                    if let image {
                        Image(image).resizable().scaledToFit().frame(width: 20, height: 20)
                    } else if let icon {
                        Image(systemName: icon).font(.subheadline.weight(.semibold))
                    }
                }
                .frame(width: 34, height: 34).background(Color.inner, in: .rect(cornerRadius: 10)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Color.muted) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 10)
        .frame(minHeight: 58)
        .contentShape(.rect)
    }
}

struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.muted).accessibilityHidden(true) }
}

struct MainButton: ButtonStyle {
    var filled = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(filled ? Color.onInk : Color.ink)
            .background(filled ? Color.ink : .clear, in: .rect(cornerRadius: 16))
            .overlay { if !filled { RoundedRectangle(cornerRadius: 16).stroke(Color.line) } }
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

/// The live dot from the logo.
struct LiveDot: View {
    var body: some View {
        Circle().fill(Color.heart).frame(width: 18, height: 18)
            .padding(8).overlay { Circle().stroke(Color.heart.opacity(0.35), lineWidth: 4) }
            .padding(2).accessibilityHidden(true)
    }
}

struct ErrorText: View {
    let text: String?
    let id: String
    var body: some View {
        if let text { Text(text).font(.footnote).foregroundStyle(Color.bad).padding(.horizontal, 4).accessibilityIdentifier(id) }
    }
}

import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static let userBubble = Color(hex: 0x0A7AFF)
    static let councilBubble = Color(hex: 0x1B7F3B)
    /// Text on the yellow and orange bubbles, where white is too hard to read.
    static let darkInk = Color(hex: 0x231A08)
}

extension ProviderID {
    var color: Color {
        switch self {
        case .claude: Color(hex: 0x1D4FA3)
        case .chatGPT: Color(hex: 0xFF8A1F)
        case .gemini: Color(hex: 0x6F42C1)
        case .grok: Color(hex: 0xFFDC2E)
        }
    }

    /// Text and symbols on top of `color`.
    var ink: Color {
        switch self {
        case .claude, .gemini: .white
        case .chatGPT, .grok: .darkInk
        }
    }

    var initial: String {
        switch self {
        case .claude: "C"
        case .chatGPT: "GPT"
        case .gemini: "G"
        case .grok: "X"
        }
    }
}

struct Avatar: View {
    let provider: ProviderID
    var size: CGFloat = 28

    var body: some View {
        Text(provider.initial)
            .font(.system(size: size * (provider.initial.count > 1 ? 0.32 : 0.46), weight: .semibold, design: .rounded))
            .foregroundStyle(provider.ink)
            .frame(width: size, height: size)
            .background(provider.color.gradient, in: Circle())
            .accessibilityHidden(true)
    }
}

struct CouncilAvatar: View {
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: "person.3.fill")
            .font(.system(size: size * 0.36, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.councilBubble.gradient, in: Circle())
            .accessibilityHidden(true)
    }
}

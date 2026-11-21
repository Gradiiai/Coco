#if !APPSTORE
import SwiftUI

// MARK: - VoiceListeningView

/// Content of the island while the voice engine is listening for a command.
/// Shown when `AppState.view == .listening`.
///
/// `isActive` must be true only when this view is the currently displayed island view.
/// Pass `state.view == .listening` from IslandViewContent. This prevents the MicDot
/// animation from running while the view is off-screen (ForEach instantiates all views).
struct VoiceListeningView: View {
    let isActive: Bool
    @ObservedObject private var voice = VoiceEngine.shared
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var caption = VoiceCaptionManager.shared.state

    /// Header while the notch is open for the exchange: listening, thinking, then answering.
    private var header: String {
        switch state.voiceSubState {
        case .thinking: String(localized: "voice.thinking")
        case .speaking: VoiceSettings.assistantName
        default:        String(localized: "Listening\u{2026}")
        }
    }

    /// Question text to show above transcript when re-listening after a .question outcome.
    private var pendingQuestionText: String? {
        if case .question(let text) = state.voiceResult?.outcome { return text }
        return nil
    }

    var body: some View {
        ZStack {
            CardBackground(wash: .cyan)

            HStack(spacing: 0) {
                Spacer().frame(width: 110)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        MicDotView(active: isActive)
                        Text(header)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color(hex: "#F5F6F8"))
                    }

                    if let question = pendingQuestionText {
                        Text(question)
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#F97316"))
                            .lineLimit(2)
                    } else if voice.commandTranscript.isEmpty {
                        Text("Say your command", tableName: "Localizable")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#8E939C"))
                    }

                    if !caption.responseLine.isEmpty, state.voiceSubState != .listening {
                        if !caption.userLine.isEmpty {
                            Text(caption.userLine)
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#8E939C"))
                                .lineLimit(1)
                        }
                        Text(caption.responseLine)
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#F5F6F8"))
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !voice.commandTranscript.isEmpty {
                        Text(voice.commandTranscript)
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#C8CBD0"))
                            .lineLimit(2)
                            .animation(.easeOut(duration: 0.1), value: voice.commandTranscript)
                    }
                }
                .padding(.trailing, 18)

                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - MicDotView

/// Pulsing microphone indicator. Animation only runs when `active` is true,
/// preventing CPU waste when the view is in the ForEach but not visible.
private struct MicDotView: View {
    let active: Bool
    @State private var pulsing = false

    var body: some View {
        Circle()
            .fill(Color(hex: "#F97316"))
            .frame(width: 8, height: 8)
            .scaleEffect((active && pulsing) ? 1.35 : 1.0)
            .opacity((active && pulsing) ? 0.65 : 1.0)
            .animation(
                active
                    ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                    : .default,
                value: pulsing
            )
            .onChange(of: active) { _, newValue in pulsing = newValue }
            .onAppear  { pulsing = active }
            .onDisappear { pulsing = false }
    }
}
#endif

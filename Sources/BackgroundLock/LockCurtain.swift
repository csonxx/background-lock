import SwiftUI

struct CurtainPrompt: Equatable {
    let message: String
    let dots: String
    let warning: Bool
    let trialSeconds: Int?

    @MainActor init(feedback: UnlockCode.Feedback, secureInput: Bool, trialSeconds: Int?) {
        self.trialSeconds = trialSeconds
        if secureInput {
            message = tr("unlock.secure")
            warning = true
            dots = ""
            return
        }
        switch feedback {
        case .idle, .unlocked:
            message = tr("unlock.begin")
        case .typing:
            message = trialSeconds == nil ? tr("unlock.normal") : tr("unlock.trial")
        case .releasing:
            message = tr("unlock.release")
        case .tooLong:
            message = tr("unlock.long")
        case .incorrect:
            message = tr("unlock.retry")
        case .wait(let seconds):
            message = tr("unlock.wait", seconds)
        }
        if case .typing(let count) = feedback {
            dots = String(repeating: "•", count: count)
        } else {
            dots = ""
        }
        warning = feedback == .incorrect || feedback == .tooLong
    }
}

struct CurtainContent: View {
    let artwork: Artwork
    let black: Bool
    let date: Date
    let prompt: CurtainPrompt

    var body: some View {
        MoonlightClock(date: date, artwork: artwork, black: black)
            .overlay(alignment: .bottom) {
                VStack(spacing: 10) {
                    if let seconds = prompt.trialSeconds {
                        Text(tr("trial.left", seconds)).font(.system(size: 15, weight: .medium))
                            .monospacedDigit()
                    }
                    if !prompt.dots.isEmpty {
                        Text(prompt.dots).font(.system(size: 22, design: .monospaced)).tracking(3)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Label(prompt.message, systemImage: prompt.warning ? "exclamationmark.triangle.fill" : "lock.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(prompt.warning ? Color.yellow : .white)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.horizontal, 21).padding(.vertical, 13)
                .background(.black.opacity(black ? 0 : 0.52), in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 12).padding(.bottom, 42)
            }
            .allowsHitTesting(false)
    }
}

@MainActor
final class LockCurtain {
    private let panel: NSPanel
    private let content: NSHostingView<CurtainContent>

    init(frame: NSRect, artwork: Artwork, black: Bool) {
        panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(frame, display: false)
        panel.level = .screenSaver
        panel.collectionBehavior = [
            .canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle
        ]
        panel.isOpaque = true
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .black

        let prompt = CurtainPrompt(feedback: .idle, secureInput: false, trialSeconds: nil)
        content = NSHostingView(rootView: CurtainContent(artwork: artwork, black: black, date: Date(), prompt: prompt))
        content.sizingOptions = []
        content.safeAreaRegions = []
        panel.contentView = content
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func close() {
        panel.orderOut(nil)
    }

    func refresh(feedback: UnlockCode.Feedback, secureInput: Bool, trialSeconds: Int?) {
        let now = Date()
        let prompt = CurtainPrompt(feedback: feedback, secureInput: secureInput, trialSeconds: trialSeconds)
        let old = content.rootView
        guard prompt != old.prompt || !Calendar.current.isDate(old.date, equalTo: now, toGranularity: .minute) else {
            return
        }
        content.rootView = CurtainContent(artwork: old.artwork, black: old.black, date: now, prompt: prompt)
    }
}

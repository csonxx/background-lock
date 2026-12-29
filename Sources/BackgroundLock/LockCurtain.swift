import SwiftUI

struct CurtainPrompt: Equatable {
    let message: String
    let dots: String
    let warning: Bool
    let trialSeconds: Int?
    let showsEntry: Bool
    let hint: String?

    @MainActor init(feedback: UnlockCode.Feedback, secureInput: Bool, trialSeconds: Int?) {
        self.trialSeconds = trialSeconds
        if secureInput {
            message = tr("unlock.secure")
            warning = true
            dots = ""
            showsEntry = false
            hint = nil
            return
        }
        switch feedback {
        case .idle, .unlocked:
            message = tr("unlock.begin")
        case .typing:
            message = trialSeconds == nil ? tr("unlock.normal") : tr("unlock.trial")
        case .verifying:
            message = tr("unlock.verifying")
        case .releasing:
            message = tr("unlock.release")
        case .tooLong:
            message = tr("unlock.long")
        case .incorrect:
            message = tr(trialSeconds == nil ? "unlock.retry" : "unlock.retryTrial")
        case .wait(let seconds):
            message = tr("unlock.wait", seconds)
        }
        switch feedback {
        case .typing, .incorrect:
            showsEntry = true
            hint = tr(trialSeconds == nil ? "unlock.confirm" : "unlock.confirmTrial")
        case .tooLong:
            showsEntry = true
            hint = nil
        case .idle, .unlocked:
            showsEntry = false
            hint = tr(trialSeconds == nil ? "unlock.ready" : "unlock.readyTrial")
        case .wait, .releasing, .verifying:
            showsEntry = false
            hint = nil
        }
        if case .typing(let count) = feedback {
            dots = String(repeating: "•", count: count)
        } else if feedback == .tooLong {
            dots = String(repeating: "•", count: UnlockCode.length.upperBound)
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
            .overlay {
                GeometryReader { geometry in
                    let compact = geometry.size.height < 500
                    VStack {
                        Spacer(minLength: 0)
                        promptCard(compact: compact)
                            .frame(maxWidth: 440)
                            .padding(.bottom, geometry.size.height * (compact ? 0.04 : black ? 0.10 : 0.16))
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity)
                }
            }
            .environment(\.locale, Localization.shared.locale)
            .allowsHitTesting(false)
    }

    private func promptCard(compact: Bool) -> some View {
        VStack(spacing: compact ? 7 : 13) {
            if let seconds = prompt.trialSeconds {
                Text(tr("trial.left", seconds))
                    .font(.system(size: 14, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Veil.accent)
            }
            HStack(spacing: 10) {
                if prompt.warning {
                    Image(systemName: "exclamationmark.triangle.fill")
                } else if !prompt.showsEntry {
                    Image(systemName: prompt.hint == nil ? "lock.fill" : "return")
                        .font(.system(size: 17, weight: .bold))
                        .frame(width: 38, height: 30)
                        .foregroundStyle(Veil.background)
                        .background(Veil.accent, in: RoundedRectangle(cornerRadius: 7))
                }
                Text(prompt.message)
            }
            .font(.system(size: compact ? 17 : 20, weight: .semibold))
            .foregroundStyle(prompt.warning ? Color.yellow : .white)
            if prompt.showsEntry {
                // A visual echo of masked input only. A focused field would take
                // keyboard focus away from the automation running underneath.
                HStack(spacing: 9) {
                    Image(systemName: "lock.fill").foregroundStyle(Veil.accent)
                    if prompt.dots.isEmpty {
                        Capsule().fill(Veil.accent).frame(width: 2, height: 21)
                        Text(tr("unlock.placeholder")).font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.78))
                    } else {
                        Text(prompt.dots)
                            .font(.system(size: 20, design: .monospaced)).tracking(2)
                            .lineLimit(1).minimumScaleFactor(0.55)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(height: compact ? 40 : 50)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(prompt.warning ? Color.yellow : Veil.accent, lineWidth: 2))
            }
            if let hint = prompt.hint {
                Text(hint).font(.system(size: compact ? 13 : 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.87))
            }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, compact ? 10 : 18)
        .background(Veil.canvas.opacity(black ? 1 : 0.93), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.18)))
        .shadow(color: .black.opacity(0.24), radius: 14, y: 5)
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

    func refresh(feedback: UnlockCode.Feedback, secureInput: Bool, trialSeconds: Int?, dimmed: Bool = false) {
        // The opaque panel stays in place. Hiding only its content leaves a
        // fully black surface without activating a window or changing focus.
        content.isHidden = dimmed
        guard !dimmed else { return }
        let now = Date()
        let prompt = CurtainPrompt(feedback: feedback, secureInput: secureInput, trialSeconds: trialSeconds)
        let old = content.rootView
        guard prompt != old.prompt || !Calendar.current.isDate(old.date, equalTo: now, toGranularity: .minute) else {
            return
        }
        content.rootView = CurtainContent(artwork: old.artwork, black: old.black, date: now, prompt: prompt)
    }
}

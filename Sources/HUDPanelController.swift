import AppKit
import Foundation
import SwiftUI

@MainActor
final class HUDPanelController {
    private let panel: NSPanel
    private let hostingView: NSHostingView<HUDOverlayView>
    private var hideWorkItem: DispatchWorkItem?
    private var currentState: SessionState = .idle
    private var recordingLevel: Float = 0

    init() {
        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 180, height: 48),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        self.panel.isFloatingPanel = true
        self.panel.level = .screenSaver
        self.panel.hasShadow = false
        self.panel.backgroundColor = .clear
        self.panel.isOpaque = false
        self.panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.panel.isMovable = false
        self.panel.hidesOnDeactivate = false
        self.panel.ignoresMouseEvents = true

        self.hostingView = NSHostingView(rootView: HUDOverlayView(presentation: .placeholder))
        self.hostingView.frame = self.panel.contentRect(forFrameRect: self.panel.frame)
        self.hostingView.autoresizingMask = [.width, .height]
        self.panel.contentView = self.hostingView
    }

    func update(for state: SessionState) {
        self.currentState = state
        self.hideWorkItem?.cancel()
        self.hideWorkItem = nil

        guard state != .idle else {
            self.panel.orderOut(nil)
            return
        }

        let screen = self.targetScreen()
        let presentation = HUDPresentation(
            state: state,
            attachedToMenuBar: self.screenHasNotch(screen),
            recordingLevel: self.recordingLevel
        )
        let frame = self.frame(for: presentation, on: screen)

        self.hostingView.rootView = HUDOverlayView(presentation: presentation)

        if self.panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                self.panel.animator().setFrame(frame, display: true)
            }
        } else {
            self.panel.setFrame(frame, display: true)
        }

        self.panel.orderFrontRegardless()

        switch state {
        case .success:
            self.scheduleHide(after: 1.0)
        case .nothingTranscribed:
            self.scheduleHide(after: 1.5)
        case .error:
            self.scheduleHide(after: 3.0)
        case .recording, .transcribing, .idle:
            break
        }
    }

    func setRecordingLevel(_ level: Float) {
        self.recordingLevel = max(0, min(level, 1))

        guard self.currentState == .recording, self.panel.isVisible else { return }
        let screen = self.targetScreen()
        let presentation = HUDPresentation(
            state: self.currentState,
            attachedToMenuBar: self.screenHasNotch(screen),
            recordingLevel: self.recordingLevel
        )
        self.hostingView.rootView = HUDOverlayView(presentation: presentation)
    }

    private func scheduleHide(after delay: TimeInterval) {
        let workItem = DispatchWorkItem { [weak self] in
            self?.panel.orderOut(nil)
        }
        self.hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func targetScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func screenHasNotch(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0
    }

    private func frame(for presentation: HUDPresentation, on screen: NSScreen) -> NSRect {
        let width = presentation.width
        let height = presentation.height
        let x = screen.frame.midX - width / 2
        let y: CGFloat
        if presentation.attachedToMenuBar {
            y = screen.frame.maxY - height
        } else {
            y = screen.visibleFrame.maxY - height - 18
        }
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

private struct HUDPresentation: Equatable {
    enum Style: Equatable {
        case recording
        case transcribing
        case success
        case nothing
        case error
    }

    let style: Style
    let title: String
    let attachedToMenuBar: Bool
    let recordingLevel: Float

    static let placeholder = HUDPresentation(state: .recording, attachedToMenuBar: false, recordingLevel: 0)

    init(state: SessionState, attachedToMenuBar: Bool, recordingLevel: Float) {
        self.attachedToMenuBar = attachedToMenuBar
        self.recordingLevel = recordingLevel
        switch state {
        case .recording:
            self.style = .recording
            self.title = "Listening"
        case .transcribing:
            self.style = .transcribing
            self.title = "Transcribing"
        case .success:
            self.style = .success
            self.title = "Inserted"
        case .nothingTranscribed:
            self.style = .nothing
            self.title = "Nothing heard"
        case let .error(message):
            self.style = .error
            self.title = message
        case .idle:
            self.style = .recording
            self.title = "Listening"
        }
    }

    var width: CGFloat {
        switch self.style {
        case .recording:
            172
        case .transcribing:
            188
        case .success:
            118
        case .nothing:
            166
        case .error:
            min(max(CGFloat(self.title.count) * 7.0 + 74, 220), 420)
        }
    }

    var height: CGFloat {
        switch self.style {
        case .recording:
            48
        case .transcribing:
            44
        case .success, .nothing, .error:
            42
        }
    }
}

private struct HUDOverlayView: View {
    let presentation: HUDPresentation

    var body: some View {
        Group {
            if self.presentation.attachedToMenuBar {
                self.content
                    .background(Color.black.opacity(0.96))
                    .clipShape(
                        UnevenRoundedRectangle(
                            cornerRadii: .init(bottomLeading: 16, bottomTrailing: 16),
                            style: .continuous
                        )
                    )
                    .overlay(
                        UnevenRoundedRectangle(
                            cornerRadii: .init(bottomLeading: 16, bottomTrailing: 16),
                            style: .continuous
                        )
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )
            } else {
                self.content
                    .background(Color.black.opacity(0.96))
                    .clipShape(Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }

    private var content: some View {
        HStack(spacing: 10) {
            self.leadingVisual
            self.title
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    @ViewBuilder
    private var leadingVisual: some View {
        switch self.presentation.style {
        case .recording:
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                HUDWaveformView(mode: .recording, level: self.presentation.recordingLevel)
            }
        case .transcribing:
            HUDWaveformView(mode: .processing, level: 0)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.green)
        case .nothing:
            Image(systemName: "waveform.slash")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.82))
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.orange)
        }
    }

    private var title: some View {
        Text(self.presentation.title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

private enum HUDWaveMode {
    case recording
    case processing
}

private struct HUDWaveformView: View {
    let mode: HUDWaveMode
    let level: Float

    private let barCount = 8
    private static let recordingProfile: [CGFloat] = [0.28, 0.5, 0.78, 1.0, 1.0, 0.78, 0.5, 0.28]

    var body: some View {
        Group {
            if self.mode == .recording {
                HStack(spacing: 2.5) {
                    ForEach(0 ..< self.barCount, id: \.self) { index in
                        Capsule()
                            .fill(Color.white)
                            .frame(width: 3, height: self.recordingBarHeight(at: index))
                            .opacity(self.recordingBarOpacity(at: index))
                    }
                }
                .frame(height: 20)
                .animation(.spring(response: 0.18, dampingFraction: 0.82), value: self.level)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate

                    HStack(spacing: 2.5) {
                        ForEach(0 ..< self.barCount, id: \.self) { index in
                            Capsule()
                                .fill(Color.white)
                                .frame(width: 3, height: self.processingBarHeight(at: index, time: time))
                                .opacity(self.processingBarOpacity(at: index, time: time))
                        }
                    }
                    .frame(height: 18)
                }
            }
        }
    }

    private func recordingBarHeight(at index: Int) -> CGFloat {
        let floor: CGFloat = 3
        let ceiling: CGFloat = 20
        let gatedLevel = max(0, CGFloat(self.level) - 0.02) / 0.98
        let shapedLevel = min(gatedLevel * Self.recordingProfile[index] * 1.15 + 0.02, 1)
        return floor + (ceiling - floor) * shapedLevel
    }

    private func recordingBarOpacity(at index: Int) -> Double {
        let floor = 0.38
        let shapedLevel = min(Double(self.level) * Double(Self.recordingProfile[index]) * 1.2 + 0.08, 1)
        return floor + shapedLevel * 0.62
    }

    private func processingBarHeight(at index: Int, time: TimeInterval) -> CGFloat {
        let base = 6.0
        let amplitude = 7.0
        let speed = 4.8
        let phase = time * speed - Double(index) * 0.42
        let value = 0.5 + 0.5 * sin(phase)
        return base + CGFloat(value) * amplitude
    }

    private func processingBarOpacity(at index: Int, time: TimeInterval) -> Double {
        let speed = 3.6
        let phase = time * speed + Double(index) * 0.55
        return 0.42 + (0.5 + 0.5 * sin(phase)) * 0.5
    }
}

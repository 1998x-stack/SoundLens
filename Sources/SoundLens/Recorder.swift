import SwiftUI
import Core
import Audio

// Opt-in file probe only. Mark the first drawn text in a visible window,
// independently of the main-actor state update or exercise polling interval.
private struct PartialRenderer: TextRenderer {
    let visible: @MainActor @Sendable () -> Void

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
        if !layout.isEmpty { Task { @MainActor in visible() } }
    }
}

func clockText(_ ns: Int64) -> String {
    let seconds = ns / 1_000_000_000
    return String(format: "%02lld:%02lld:%02lld", seconds / 3600, seconds / 60 % 60, seconds % 60)
}

struct Meter: View {
    let levels: [Float]
    var body: some View {
        Canvas { context, size in
            for (i, value) in levels.reversed().enumerated() {
                let h = min(size.height, CGFloat(sqrt(max(0, value))) * size.height * 1.6)
                let bar = CGRect(x: size.width - CGFloat(i + 1) * 4, y: (size.height - h)/2, width: 2.5, height: max(1,h))
                context.fill(Path(roundedRect: bar, cornerRadius: 1.25), with: .color(.teal))
            }
        }
        .frame(height: 27)
        .accessibilityLabel("Input volume")
        .accessibilityValue("\(Int((levels.last ?? 0) * 100)) percent")
    }
}

struct Recorder: View {
    @Bindable var model: Model
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var state: LiveState { model.live }
    var idle: Bool { state.phase == .idle }
    var running: Bool { state.phase == .recording }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: running ? "record.circle.fill" : "waveform.circle.fill")
                    .font(.title2).foregroundStyle(running ? Color.red : Color.teal)
                Text(idle ? "SoundLens" : state.phase.rawValue).fontWeight(.semibold)
                if !idle { Text(clockText(state.elapsed)).monospacedDigit() }
                Spacer()
                Button(model.recorderMode == .captions ? "Compact" : "Live captions", systemImage: "captions.bubble") {
                    model.display(model.recorderMode == .captions ? .compact : .captions)
                }
                .help(model.recorderMode == .captions ? "Return to compact recorder" : "Show larger live captions")
                Button(model.recorderMode == .focus ? "Compact" : "Focus transcript",
                       systemImage: model.recorderMode == .focus ? "chevron.up" : "chevron.down") {
                    model.display(model.recorderMode == .focus ? .compact : .focus)
                }
                Button("Open library", systemImage: "books.vertical") { model.open() }
                Button("Hide recorder", systemImage: "minus") { model.panel?.orderOut(nil) }
            }
            .buttonStyle(.plain).labelStyle(.iconOnly)
            if idle {
                HStack {
                    Picker("Source", selection: $model.source) {
                        Text("Microphone").tag("Microphone")
                        Text("System audio").tag("System audio")
                    }.labelsHidden().frame(width: 138)
                    Language(model: model)
                    Spacer()
                    Button("Record", systemImage: "record.circle") { model.start() }
                        .buttonStyle(.borderedProminent).tint(.red).disabled(model.working)
                }
            } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading) {
                        Text(state.source).font(.callout.bold())
                        Text("Part \(state.segment)").font(.caption).foregroundStyle(.secondary)
                    }
                    Meter(levels: state.levels)
                    Group {
                        Button(state.thought ? "End thought" : "Capture thought", systemImage: state.thought ? "arrow.uturn.left" : "bubble.left") {
                            model.thought()
                        }.disabled(!running)
                        Button(state.phase == .paused ? "Resume" : "Pause", systemImage: state.phase == .paused ? "play.fill" : "pause.fill") {
                            model.pause()
                        }.disabled(!running && state.phase != .paused)
                    }
                    Button("New segment", systemImage: "text.badge.plus") { model.mark() }.disabled(!running || state.thought)
                    Button("Stop", systemImage: "stop.fill") { model.confirmStop() }.disabled(state.phase == .stopping).tint(.red)
                }.labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            let caption = Text(!state.notice.isEmpty ? state.notice : !model.message.isEmpty ? model.message :
                    idle ? (model.retain ? "Keep audio and text · Record only with permission" : "Text only · Record only with permission") :
                    state.partial.isEmpty ? state.recent.last ?? "Listening for speech…" : state.partial)
                .font(model.recorderMode == .captions ? .title3 : .caption)
                .foregroundStyle(model.recorderMode == .captions ? .primary : .secondary)
                .lineLimit(model.recorderMode == .captions ? 2 : 1)
                .truncationMode(model.recorderMode == .captions ? .head : .tail)
            if let trace = state.trace, !idle, state.notice.isEmpty, model.message.isEmpty,
               state.partial.rangeOfCharacter(from: .alphanumerics) != nil {
                caption.textRenderer(PartialRenderer { [weak model] in
                    trace.mark(.drawn)
                    guard let model, model.live.trace === trace,
                          model.panel?.isVisible == true else { return }
                    trace.mark(.panelVisible)
                    guard model.panel?.occlusionState.contains(.visible) == true
                    else { return }
                    trace.mark(.visible)
                })
            } else { caption }
            if model.recorderMode == .focus {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if !state.notice.isEmpty { Text(state.notice).foregroundStyle(.orange) }
                        ForEach(Array(state.recent.enumerated()), id: \.offset) { Text($0.element) }
                        Text(state.partial).foregroundStyle(.secondary)
                        if idle && state.recent.isEmpty {
                            Text("Choose a source and press Record. For existing audio files, open the library and choose Transcribe file.")
                        }
                    }.font(.body).frame(maxWidth: .infinity, alignment: .leading)
                }.defaultScrollAnchor(.bottom)
                HStack {
                    Button("Bookmark", systemImage: "bookmark") { model.mark(true) }.disabled(!running || state.thought)
                    Spacer()
                    Button("Workspace") { model.open() }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(width: model.recorderMode.size.width, height: model.recorderMode.size.height)
        .background { if opaque { Color(nsColor: .windowBackgroundColor) } else { Rectangle().fill(.regularMaterial) } }
        .clipShape(.rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.secondary.opacity(0.25)))
    }
}

struct Language: View {
    @Bindable var model: Model
    var body: some View {
        Picker("Speech language", selection: $model.locale) {
            Text("English").tag("en-US")
            Text("普通话").tag("zh-CN")
        }.labelsHidden().frame(width: 105)
    }
}

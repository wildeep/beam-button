import LapelKit
import SwiftUI

/// Positions a picture in the round display before it's added.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @State private var pending: PendingImport
    private let originalName: String
    @State private var dragStart: Framing?
    @State private var zoomStart: Double?
    /// The section of the movie that `pending.picture` shows.
    @State private var convertedSection: MovieSection?
    @State private var couldNotConvert = false
    @FocusState private var isPreviewFocused: Bool

    /// Smaller for movies, to make room for their controls.
    private var side: Double { pending.section == nil ? 280 : 200 }

    init(pending: PendingImport) {
        _pending = State(initialValue: pending)
        originalName = pending.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let format = pending.picture.convertedFrom {
                    Text("The button doesn’t support this format (\(format)). Lapel can convert a copy. The original file doesn’t change.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            RoundPreview(image: Picture.render(pending.picture.images[firstFrame], framing: pending.framing), symbol: "photo")
                .frame(width: side, height: side)
                .contentShape(.circle)
                .gesture(drag.simultaneously(with: magnify))
                .focusable()
                .focused($isPreviewFocused)
                .onMoveCommand { direction in
                    switch direction {
                    case .left: move(x: -0.02, y: 0)
                    case .right: move(x: 0.02, y: 0)
                    case .up: move(x: 0, y: -0.02)
                    case .down: move(x: 0, y: 0.02)
                    @unknown default: break
                    }
                }
                .accessibilityElement()
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel("Preview of \(pending.name)")
                .accessibilityHint("Use the arrow keys to move the picture.")
                .accessibilityAction(named: "Move Left") { move(x: -0.1, y: 0) }
                .accessibilityAction(named: "Move Right") { move(x: 0.1, y: 0) }
                .accessibilityAction(named: "Move Up") { move(x: 0, y: -0.1) }
                .accessibilityAction(named: "Move Down") { move(x: 0, y: 0.1) }
                .frame(maxWidth: .infinity)

            Form {
                TextField("Name:", text: $pending.name)
                Slider(value: zoom, in: Framing.zoomRange) { Text("Zoom:") }
                if let section = pending.section { controls(for: section) }
                if isLimited, total > frameCount { frameControls }
            }

            if isLimited, frameCount > 1 {
                HStack(spacing: 32) {
                    thumbnail(firstFrame, label: "First Frame")
                    thumbnail(firstFrame + frameCount - 1, label: "Last Frame")
                }
                .frame(maxWidth: .infinity)
            }

            if let space = spaceMessage {
                Text(space)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if couldNotConvert {
                Label("Lapel couldn’t convert this part of the movie. Choose another part.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .lineLimit(3, reservesSpace: true)
            } else if pending.section != nil {
                Text("The GIF has \(frameCount) frames and no sound. Parts longer than 3 seconds play less smoothly. Adding it takes about \(uploadTime).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3, reservesSpace: true)  // Keeps the sheet's size while a slider moves.
            }

            if pending.picture.originalFrameCount > pending.picture.images.count {
                Text("This animation has \(pending.picture.originalFrameCount) frames. Lapel adds \(pending.picture.images.count) evenly spaced frames, the most that the button can play. Its length stays the same.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if isConverting {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Converting")
                }
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button(pending.picture.convertedFrom == nil ? "Add" : "Convert and Add") {
                    close()
                    model.startUpload(of: pending)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(pending.name.trimmingCharacters(in: .whitespaces).isEmpty || !model.canChange
                          || isConverting || couldNotConvert || model.usableSlots == 0)
            }
        }
        .padding(20)
        .frame(width: 380)
        .defaultFocus($isPreviewFocused, true)
        .task(id: pending.section) { await convertSection() }
        .onChange(of: total) { pending.firstFrame = 0 }
    }

    // MARK: Space

    private var total: Int { pending.picture.images.count }
    private var frameCount: Int { pending.frameCount(fitting: model.usableSlots) }
    /// Whether only some of the frames fit on the button.
    private var isLimited: Bool { frameCount < total }
    private var firstFrame: Int { min(pending.firstFrame, total - frameCount) }

    private var frameControls: some View {
        LabeledContent("Frames:") {
            HStack {
                Slider(value: Binding { Double(firstFrame) } set: { pending.firstFrame = Int($0.rounded()) },
                       in: 0 ... Double(total - frameCount), step: 1) { Text("First Frame") }
                    .labelsHidden()
                    .accessibilityValue(frameRange)
                Text(frameRange)
                    .monospacedDigit()
                    .frame(width: 64, alignment: .trailing)
            }
        }
    }

    private var frameRange: String {
        frameCount == 1 ? "\(firstFrame + 1) of \(total)" : "\(firstFrame + 1)–\(firstFrame + frameCount) of \(total)"
    }

    private func thumbnail(_ number: Int, label: String) -> some View {
        VStack(spacing: 4) {
            RoundPreview(image: Picture.render(pending.picture.images[number], framing: pending.framing),
                         symbol: "photo")
                .frame(width: 64, height: 64)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), frame \(number + 1)")
    }

    private var spaceMessage: String? {
        if model.usableSlots == 0 {
            return "The button is full. Delete an item, and then try again."
        }
        guard isLimited else { return nil }
        let counted = model.slotTable == nil
            ? " Lapel counts space exactly after the button is plugged in with a USB cable." : ""
        if frameCount == 1 {
            return "The button has room for one more picture, so Lapel adds a single frame as a still image. Choose the frame with the slider." + counted
        }
        return "The button has room for \(frameCount) of the \(total) frames. Choose which ones to add with the slider." + counted
    }

    private var title: String {
        guard pending.picture.convertedFrom != nil else { return "Position the Picture" }
        return pending.picture.isAnimated ? "Convert “\(originalName)” to a GIF?" : "Convert “\(originalName)” to a JPEG?"
    }

    private var isConverting: Bool { pending.section != convertedSection && !couldNotConvert }

    private var uploadTime: String {
        Duration.seconds(max(10, frameCount * 7))
            .formatted(.units(allowed: [.minutes, .seconds], width: .wide, maximumUnitCount: 1))
    }

    @ViewBuilder private func controls(for section: MovieSection) -> some View {
        if section.latestStart > 0.1 {
            LabeledContent("Start:") {
                HStack {
                    Slider(value: part(\.start), in: 0 ... section.latestStart) { Text("Start") }
                        .labelsHidden()
                    time(section.start)
                }
            }
        }
        if section.longest > 1 {
            LabeledContent("Length:") {
                HStack {
                    Slider(value: part(\.length), in: 1 ... section.longest) { Text("Length") }
                        .labelsHidden()
                    time(section.length)
                }
            }
        }
    }

    private func time(_ seconds: Double) -> some View {
        Text(Duration.seconds(seconds), format: .units(allowed: [.minutes, .seconds], width: .narrow,
                                                       fractionalPart: .show(length: 1)))
            .monospacedDigit()
            .frame(width: 64, alignment: .trailing)
    }

    private func part(_ path: WritableKeyPath<MovieSection, Double>) -> Binding<Double> {
        Binding { pending.section?[keyPath: path] ?? 0 } set: { value in
            guard var section = pending.section else { return }
            section[keyPath: path] = value
            section.start = min(section.start, section.latestStart)
            pending.section = section
        }
    }

    /// Reads the frames again after the user picks another part of the movie.
    private func convertSection() async {
        guard let section = pending.section else { return }
        // The first section was converted before the sheet opened.
        if convertedSection == nil, section == MovieSection(movie: section.movie) {
            convertedSection = section
            return
        }
        couldNotConvert = false
        do {
            try await Task.sleep(for: .milliseconds(150))  // Wait for the slider to settle.
            let picture = try await section.picture()
            try Task.checkCancellation()
            pending.picture = picture
            convertedSection = section
        } catch {
            if !Task.isCancelled { couldNotConvert = true }
        }
    }

    private func close() { model.imports.removeAll { $0.id == pending.id } }

    private var zoom: Binding<Double> {
        Binding { pending.framing.zoom } set: { value in update { $0.zoom = value } }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let start = dragStart ?? pending.framing
                dragStart = start
                update {
                    $0.x = start.x + value.translation.width / side
                    $0.y = start.y + value.translation.height / side
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = zoomStart ?? pending.framing.zoom
                zoomStart = start
                update { $0.zoom = start * value.magnification }
            }
            .onEnded { _ in zoomStart = nil }
    }

    private func move(x: Double, y: Double) {
        update {
            $0.x += x
            $0.y += y
        }
    }

    private func update(_ change: (inout Framing) -> Void) {
        var framing = pending.framing
        change(&framing)
        pending.framing = framing.clamped(width: pending.picture.width, height: pending.picture.height)
    }
}

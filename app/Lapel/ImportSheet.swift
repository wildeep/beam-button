import LapelKit
import SwiftUI

/// Positions a picture in the round display before it's added.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @State var pending: PendingImport
    @State private var dragStart: Framing?
    @State private var zoomStart: Double?
    @FocusState private var isPreviewFocused: Bool

    private static let side = 280.0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Position the Picture").font(.headline)

            RoundPreview(image: Picture.render(pending.picture.images[0], framing: pending.framing), symbol: "photo")
                .frame(width: Self.side, height: Self.side)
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
            }

            if pending.picture.originalFrameCount > pending.picture.images.count {
                Text("This GIF has \(pending.picture.originalFrameCount) frames. Lapel adds \(pending.picture.images.count) evenly spaced frames, the most that the button can play. The GIF’s length stays the same.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    close()
                    model.startUpload(of: pending)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(pending.name.trimmingCharacters(in: .whitespaces).isEmpty || !model.canChange)
            }
        }
        .padding(20)
        .frame(width: 380)
        .defaultFocus($isPreviewFocused, true)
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
                    $0.x = start.x + value.translation.width / Self.side
                    $0.y = start.y + value.translation.height / Self.side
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

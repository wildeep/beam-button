import SwiftUI

/// Picks a run of `count` frames out of `total`. The track has a detent for
/// every frame, and the selection is as wide as the run, so its width shows
/// how much of the animation fits.
struct FramePicker: View {
    let total: Int
    let count: Int
    @Binding var first: Int
    @State private var dragStart: Int?

    private var latestFirst: Int { max(0, total - count) }

    var body: some View {
        GeometryReader { geometry in
            let step = geometry.size.width / Double(max(total, 1))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                    .frame(height: 4)
                ticks(step: step)
                RoundedRectangle(cornerRadius: 5)
                    .fill(.tint.opacity(0.2))
                    .strokeBorder(.tint, lineWidth: 2)
                    .frame(width: step * Double(count))
                    .offset(x: step * Double(first))
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(drag(step: step))
        }
        .frame(height: 22)
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .left: move(to: first - 1)
            case .right: move(to: first + 1)
            default: break
            }
        }
        .sensoryFeedback(.alignment, trigger: first)
        .accessibilityElement()
        .accessibilityLabel("Frames")
        .accessibilityValue("\(first + 1) to \(first + count) of \(total)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(to: first + 1)
            case .decrement: move(to: first - 1)
            @unknown default: break
            }
        }
    }

    /// One mark in the middle of each frame's place on the track.
    private func ticks(step: Double) -> some View {
        ForEach(0 ..< total, id: \.self) { number in
            Rectangle()
                .fill(.tertiary)
                .frame(width: 1, height: 8)
                .offset(x: step * (Double(number) + 0.5) - 0.5)
        }
    }

    /// Dragging the selection moves it by whole frames. Pressing elsewhere on
    /// the track centers the selection there.
    private func drag(step: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? {
                    let frame = Int(value.startLocation.x / step)
                    let isOnSelection = (first ..< first + count).contains(frame)
                    return isOnSelection ? first : frame - count / 2
                }()
                dragStart = start
                move(to: start + Int((value.translation.width / step).rounded()))
            }
            .onEnded { _ in dragStart = nil }
    }

    private func move(to number: Int) {
        let clamped = min(max(number, 0), latestFirst)
        if clamped != first { first = clamped }
    }
}

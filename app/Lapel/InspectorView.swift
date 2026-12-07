import LapelKit
import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.phase != .connected {
            Text("No Selection")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let item = model.selectedItem {
            ItemInspector(item: item)
        } else {
            ButtonInspector()
        }
    }
}

private struct ItemInspector: View {
    @Environment(AppModel.self) private var model
    let item: StoredItem

    var body: some View {
        Form {
            Section {
                AnimatedPreview(images: model.library.images(of: item.id),
                                milliseconds: model.library.milliseconds(of: item.id), symbol: item.symbol)
                    .frame(width: 180, height: 180)
                    .frame(maxWidth: .infinity)
                    .id(item.id)
            } footer: {
                if model.library.images(of: item.id).isEmpty {
                    Text("Lapel can preview only the pictures that it added. Show this item on the button to see it.")
                }
            }
            Section {
                LabeledContent("Name", value: model.name(of: item))
                LabeledContent("Kind", value: item.typeName)
                switch item.kind {
                case .image: EmptyView()
                case .gif(let frames): LabeledContent("Frames", value: frames.formatted())
                case .slideshow(let slides): LabeledContent("Slides", value: slides.count.formatted())
                }
                LabeledContent("ID", value: item.id.description)
                    .textSelection(.enabled)
            }
            Section {
                Button("Show on Button") { model.show(item) }
                    .disabled(!model.canShowSelection)
                Button("Delete") { model.itemToDelete = item }
                    .disabled(!model.canDeleteSelection)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ButtonInspector: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Button") {
                if let battery = model.battery {
                    LabeledContent("Battery", value: (Double(battery) / 100).formatted(.percent))
                }
                LabeledContent("Items", value: model.contents.items.count.formatted())
                LabeledContent("Free Space", value: "Up to \(model.contents.freeSlots) pictures")
                    .help("Each image uses one space, and each GIF uses one for every frame. Some free space might not be usable.")
            }
            Section("Display") {
                Slider(value: percent($model.settings.brightness), in: 0 ... 100) {
                    Text("Brightness")
                } minimumValueLabel: {
                    Image(systemName: "sun.min").accessibilityLabel("Darker")
                } maximumValueLabel: {
                    Image(systemName: "sun.max").accessibilityLabel("Brighter")
                }
                .disabled(model.settings.autoAdjust)
                Toggle("Adjust to Surrounding Light", isOn: $model.settings.autoAdjust)
            }
            Section {
                Picker("Dim After", selection: $model.settings.autoDim) { delays }
                Slider(value: percent($model.settings.dimLevel), in: 0 ... 100) {
                    Text("Dimmed Brightness")
                }
                Picker("Turn Off After", selection: $model.settings.autoOff) { delays }
            } header: {
                Text("Battery Saving")
            } footer: {
                Text("Times count from the last press on the button, so a change can take effect right away. The button doesn’t turn off while it’s plugged in.")
            }
        }
        .formStyle(.grouped)
        .disabled(model.upload != nil)
        .onChange(of: model.settings) { model.saveSettings() }
    }

    private var delays: some View {
        ForEach(ButtonSettings.delays, id: \.self) { seconds in
            Text(seconds == 0 ? "Never" : Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide)))
                .tag(seconds)
        }
    }

    private func percent(_ value: Binding<Int>) -> Binding<Double> {
        Binding { Double(value.wrappedValue) } set: { value.wrappedValue = Int($0.rounded()) }
    }
}

/// Plays a GIF at its own speed. With Reduce Motion on, it plays only when the
/// user asks.
struct AnimatedPreview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let images: [CGImage]
    let milliseconds: [Int]
    let symbol: String
    @State private var number = 0
    @State private var isPlaying: Bool?

    private var plays: Bool { images.count > 1 && (isPlaying ?? !reduceMotion) }

    var body: some View {
        RoundPreview(image: images.indices.contains(number) ? images[number] : images.first, symbol: symbol)
            .overlay(alignment: .bottomTrailing) {
                if images.count > 1 {
                    Button(plays ? "Pause" : "Play", systemImage: plays ? "pause.fill" : "play.fill") {
                        isPlaying = !plays
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .help(plays ? "Pause the preview" : "Play the preview")
                }
            }
            .task(id: plays) {
                while plays, !Task.isCancelled {
                    let delay = milliseconds.indices.contains(number) ? milliseconds[number] : 100
                    // The button can't play faster than about 8 frames a second.
                    try? await Task.sleep(for: .milliseconds(max(delay, 125)))
                    if !Task.isCancelled { number = (number + 1) % images.count }
                }
            }
    }
}

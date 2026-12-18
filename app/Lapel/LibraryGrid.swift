import LapelKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var isFocused: Bool
    @State private var width = 0.0

    private static let cell = 132.0
    private static let spacing = 16.0
    /// The best choice first, because apps often copy one picture in several formats.
    private static let pasteTypes: [UTType] = [.gif, .png, .jpeg, .heic, .webP, .svg, .tiff, .bmp, .pdf]
    private var columns: Int { max(1, Int((width - Self.spacing) / (Self.cell + Self.spacing))) }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cell), spacing: Self.spacing, alignment: .top), count: columns),
                          spacing: Self.spacing) {
                    ForEach(model.contents.items) { item in
                        ItemCell(item: item, isFocused: isFocused) { select(item) }
                            .id(item.id)
                            .onTapGesture(count: 2) {
                                select(item)
                                model.showSelection()
                            }
                            .simultaneousGesture(TapGesture().onEnded { select(item) })
                            .contextMenu { menu(for: item) }
                    }
                    if let upload = model.upload { UploadCell(upload: upload) }
                }
                .padding(Self.spacing)
                .frame(maxWidth: .infinity)
                .background {
                    Color.clear.contentShape(.rect).onTapGesture { model.selection = nil }
                }
            }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
            .onChange(of: model.selection) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
        .overlay {
            if model.contents.items.isEmpty, model.upload == nil {
                ContentUnavailableView("No Pictures", systemImage: "photo",
                                       description: Text("Drag pictures here, or choose File > Add to Button."))
            }
        }
        .focusable()
        .focusEffectDisabled()  // The selection shows the focus, as in Finder.
        .focused($isFocused)
        // The grid appears after connecting, too late for a default focus.
        .onAppear { isFocused = true }
        .onChange(of: model.imports.isEmpty) { _, isEmpty in
            if isEmpty { isFocused = true }  // The sheet took the focus.
        }
        .onMoveCommand(perform: move)
        .onKeyPress(.escape) {
            guard model.selection != nil else { return .ignored }
            model.selection = nil
            return .handled
        }
        .onDeleteCommand(perform: model.canDeleteSelection ? { model.itemToDelete = model.selectedItem } : nil)
        .onPasteCommand(of: model.canChange ? [.fileURL] + Self.pasteTypes : [], perform: paste)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library")
    }

    @ViewBuilder private func menu(for item: StoredItem) -> some View {
        // Context menus hide unavailable commands instead of dimming them.
        if model.canChange {
            if !model.isShowing(item) {
                Button("Show on Button", systemImage: "eye") { model.show(item) }
                Divider()
            }
            Button("Delete", systemImage: "trash") { model.itemToDelete = item }
        }
    }

    private func select(_ item: StoredItem) {
        model.selection = item.id
        isFocused = true
    }

    private func move(_ direction: MoveCommandDirection) {
        let items = model.contents.items
        guard let index = items.firstIndex(where: { $0.id == model.selection }) else {
            model.selection = items.first?.id
            return
        }
        let forward = layoutDirection == .leftToRight ? 1 : -1
        let target = switch direction {
        case .left: index - forward
        case .right: index + forward
        case .up: index - columns
        case .down: index + columns
        @unknown default: index
        }
        if items.indices.contains(target) { model.selection = items[target].id }
    }

    private func paste(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.open([url]) } }
                }
            } else if let type = Self.pasteTypes.first(where: {
                provider.hasItemConformingToTypeIdentifier($0.identifier)
            }) {
                _ = provider.loadDataRepresentation(for: type) { data, _ in
                    if let data { Task { @MainActor in model.add(data, name: "Pasted Picture") } }
                }
            }
        }
    }
}

private struct ItemCell: View {
    @Environment(AppModel.self) private var model
    @Environment(\.controlActiveState) private var activeState
    let item: StoredItem
    let isFocused: Bool
    let select: () -> Void

    private var isSelected: Bool { model.selection == item.id }
    private var isShowing: Bool { model.isShowing(item) }
    private var isEmphasized: Bool { isSelected && isFocused && activeState == .key }

    var body: some View {
        VStack(spacing: 6) {
            RoundPreview(image: model.library.images(of: item.id).first, symbol: item.symbol)
                .frame(width: 104, height: 104)
                .padding(6)
                .background(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
            Text(model.name(of: item))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .foregroundStyle(isEmphasized ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor))
                                : AnyShapeStyle(.primary))
                .background(labelBackground, in: .rect(cornerRadius: 5))
            Label("Showing", systemImage: "eye")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .opacity(isShowing ? 1 : 0)
        }
        .contentShape(.rect)
        .help(model.name(of: item))
        .accessibilityElement()
        .accessibilityLabel(model.name(of: item))
        .accessibilityValue(isShowing ? "\(item.typeName), showing on the button" : item.typeName)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select() }
        .accessibilityAction(named: "Show on Button") { model.show(item) }
        .accessibilityAction(named: "Delete") { if model.canChange { model.itemToDelete = item } }
    }

    private var labelBackground: AnyShapeStyle {
        guard isSelected else { return AnyShapeStyle(.clear) }
        return isEmphasized ? AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor))
            : AnyShapeStyle(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
    }
}

private struct UploadCell: View {
    @Environment(AppModel.self) private var model
    let upload: AppModel.Upload

    var body: some View {
        VStack(spacing: 6) {
            RoundPreview(image: upload.preview, symbol: "photo")
                .frame(width: 104, height: 104)
                .opacity(0.5)
                .padding(6)
            Text(upload.isCanceling ? "Canceling…" : upload.name)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 4) {
                ProgressView(value: upload.progress)
                    .accessibilityLabel("Adding \(upload.name)")
                Button("Cancel", systemImage: "xmark.circle.fill") { model.cancelUpload() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
                    .help("Cancel")
                    .disabled(upload.isCanceling)
            }
        }
    }
}

/// A picture in the shape of the button's display.
struct RoundPreview: View {
    let image: CGImage?
    let symbol: String

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quinary)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .clipShape(.circle)
        .overlay { Circle().strokeBorder(.separator) }
    }
}

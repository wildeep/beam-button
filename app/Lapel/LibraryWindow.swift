import LapelKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryWindow: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("isInspectorShown") private var isInspectorShown = true
    @State private var isDropTarget = false

    var body: some View {
        @Bindable var model = model
        content
            .navigationTitle("Library")
            .navigationSubtitle(subtitle)
            .toolbar(id: "library") { toolbar }
            .inspector(isPresented: $isInspectorShown) {
                InspectorView()
                    .inspectorColumnWidth(min: 240, ideal: 270, max: 360)
            }
            .fileImporter(isPresented: $model.isChoosingFiles, allowedContentTypes: ImportedFile.types,
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.open(urls) }
            }
            .fileDialogConfirmationLabel("Choose")
            .sheet(item: firstImport) { pending in
                ImportSheet(pending: pending)
            }
            .alert(deleteTitle, isPresented: isPresented($model.itemToDelete), presenting: model.itemToDelete) { item in
                Button("Delete") { model.delete(item) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("You can’t undo this action.")
            }
            .alert(model.problem?.title ?? "", isPresented: isPresented($model.problem), presenting: model.problem) { _ in
                Button("OK") {}
            } message: { Text($0.message) }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .disconnected:
            ContentUnavailableView {
                Label(model.connectionProblem?.title ?? "No Button Connected", systemImage: "circle.dashed")
            } description: {
                Text(model.connectionProblem?.message
                     ?? "Press either button on your BEAM to wake it, and then connect.")
            } actions: {
                Button("Connect") { model.connect() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .searching:
            ContentUnavailableView {
                ProgressView()
                Text("Searching for Your Button")
            } description: {
                Text("Press either button on your BEAM, and keep it near your Mac. Close other apps that are connected to it.")
            } actions: {
                Button("Cancel") { model.disconnect() }
                    .keyboardShortcut(.cancelAction)
            }
        case .loading:
            ProgressView()
                .accessibilityLabel("Reading the button’s contents")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .connected:
            LibraryGrid()
                .overlay {
                    if isDropTarget {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.tint, lineWidth: 3)
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard model.canChange else { return false }
                    model.open(urls)
                    return true
                } isTargeted: { isDropTarget = $0 && model.canChange }
        }
    }

    @ToolbarContentBuilder private var toolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "add", placement: .primaryAction) {
            Button("Add", systemImage: "plus") { model.isChoosingFiles = true }
                .help("Add a picture to the button")
                .disabled(!model.canChange)
        }
        ToolbarItem(id: "show", placement: .primaryAction) {
            Button("Show on Button", systemImage: "eye") { model.showSelection() }
                .help("Show the selected item on the button")
                .disabled(!model.canShowSelection)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(id: "inspector", placement: .primaryAction) {
            Button("Inspector", systemImage: "sidebar.trailing") { isInspectorShown.toggle() }
                .help(isInspectorShown ? "Hide the inspector" : "Show the inspector")
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .disconnected: "Not Connected"
        case .searching: "Searching…"
        case .loading: "Connecting…"
        case .connected: model.isSimulated ? "Simulated Button" : "Connected"
        }
    }

    private var deleteTitle: String {
        model.itemToDelete.map { "Delete “\(model.name(of: $0))” from the button?" } ?? ""
    }

    private var firstImport: Binding<PendingImport?> {
        Binding {
            model.upload == nil && !model.isWorking ? model.imports.first : nil
        } set: { _ in }
    }

    private func isPresented<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }
}

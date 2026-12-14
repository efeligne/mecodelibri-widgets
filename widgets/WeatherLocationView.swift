import SwiftUI

struct WeatherLocationView: View {
    let onSelect: (String) -> Void
    let onCancel: () -> Void

    @State private var draft: String
    @FocusState private var locationFocused: Bool

    init(currentLocation: String, onSelect: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onSelect = onSelect
        self.onCancel = onCancel
        _draft = State(initialValue: currentLocation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Location", text: $draft, prompt: Text("City, country"))
                .focused($locationFocused)
                .onSubmit(save)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedLocation.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 360)
        .onAppear { locationFocused = true }
    }

    private var trimmedLocation: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmedLocation.isEmpty else { return }
        onSelect(trimmedLocation)
    }
}

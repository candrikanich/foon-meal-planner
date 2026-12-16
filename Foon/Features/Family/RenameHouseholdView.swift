import SwiftUI

/// Edit on Family's header (#412): the household's name and emoji, with the rule setup uses. Planners and the owner only;
/// the server checks the role too.
struct RenameHouseholdView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String
    @State private var isSaving = false

    init(household: Household) {
        _name = State(initialValue: household.name)
        _emoji = State(initialValue: household.emoji ?? Household.emojiChoices[0])
    }

    private var options: [String] { store.household?.emojiOptions ?? Household.emojiChoices }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Household name", text: $name, prompt: Text("The Smiths"))
                            .textContentType(.familyName)
                    } header: {
                        Text("Your household")
                    } footer: {
                        Text("A last name or a nickname. Everyone in your household will see it, and it goes in the invites you send.")
                    }

                    Section("Pick an emoji") {
                        HouseholdEmojiGrid(choices: options, selection: $emoji)
                    }

                    if let message = store.errorMessage {
                        Section {
                            Text(message).font(.foonCaption).foregroundStyle(.red)
                        }
                    }
                }
                .foonRows()
            }
            .foonGrouped()
            .navigationTitle("Edit household")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            if await store.renameHousehold(to: name, emoji: emoji) { dismiss() }
                        }
                    }
                    .disabled(isSaving || Household.validatedName(name) == nil)
                }
            }
            .interactiveDismissDisabled(isSaving)
            .onAppear { store.clearError() }
        }
    }
}

@MainActor
private func renamePreview(_ household: Household = .sample) -> some View {
    let store = HouseholdStore.preview(household: household)
    return RenameHouseholdView(household: household)
        .environment(store)
        .task { await store.load() }
}

#Preview("Edit household") { renamePreview() }

#Preview("Edit household · dark") { renamePreview().preferredColorScheme(.dark) }

#Preview("Edit household · largest text") { renamePreview().dynamicTypeSize(.accessibility5) }

#Preview("Edit household · sample's emoji") {
    renamePreview(Household(id: Household.sample.id, name: "The Sample Family", emoji: "🧪", owner: .previewUser))
}

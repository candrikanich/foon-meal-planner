import SwiftUI

/// "Let the family know" (#405): tells the planners at home, and adds a short note to the quick-list line for something the
/// shopper couldn't find. The note is optional, and when the line has no room for it the family is still told. It queues
/// with the trip when there's no signal.
struct FamilyNoteSheet: View {
    let itemName: String
    /// What the line already says, so a note that would push it past the limit (and cut an allergy note) isn't added.
    let existingNote: String?
    /// What was typed; the sender decides whether it can be added.
    let onSend: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @FocusState private var focused: Bool

    private var isFull: Bool { ListNotes.noteToAdd(typed, after: existingNote) == nil && ListNotes.familyNote(typed) != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("They were out; got corn tortillas", text: $typed, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focused)
                        .onChange(of: typed) { _, new in
                            if new.count > ListNotes.familyNoteLimit { typed = String(new.prefix(ListNotes.familyNoteLimit)) }
                        }
                } header: {
                    Text("A note for the family about \(itemName)")
                } footer: {
                    if isFull {
                        Text("This item's note is full, so your note won't be added. The family is still told.")
                            .foregroundStyle(Palette.caution)
                    } else {
                        Text("\(typed.count) of \(ListNotes.familyNoteLimit). A note is optional. It shows on the quick list, where everyone can see it.")
                    }
                }
            }
            .navigationTitle("Let the family know")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Let them know") {
                        onSend(typed)
                        dismiss()
                    }
                }
            }
            .onAppear { focused = true }
        }
        #if os(iOS)
        .presentationDetents([.medium])
        #endif
    }
}

#Preview { FamilyNoteSheet(itemName: "Tortillas", existingNote: nil) { _ in } }
#Preview("Dark") { FamilyNoteSheet(itemName: "Tortillas", existingNote: nil) { _ in }.preferredColorScheme(.dark) }
#Preview("AX2") { FamilyNoteSheet(itemName: "Tortillas", existingNote: nil) { _ in }.dynamicTypeSize(.accessibility2) }

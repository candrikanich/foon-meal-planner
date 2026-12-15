import SwiftUI

/// "Let the family know" (#405): a short note on the quick-list line for something the shopper couldn't find. It saves
/// to the line like any note, so it queues with the trip when there's no signal.
struct FamilyNoteSheet: View {
    let itemName: String
    /// What the line already says, so a note that would push it past the limit (and cut an allergy note) isn't saved.
    let existingNote: String?
    let onSend: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @FocusState private var focused: Bool

    private var note: String? { ListNotes.familyNote(typed) }
    private var isFull: Bool { note.map { !ListNotes.fits($0, after: existingNote) } ?? false }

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
                        Text("This item's note is full.").foregroundStyle(Palette.caution)
                    } else {
                        Text("\(typed.count) of \(ListNotes.familyNoteLimit). It shows on the quick list, where everyone can see it.")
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
                    Button("Save note") {
                        if let note { onSend(note) }
                        dismiss()
                    }
                    .disabled(note == nil || isFull)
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

import SwiftUI

/// A short note on a night, for anyone in the family to add, change or remove (#406). Everyone sees it; once the night's over
/// it reads as it was and has no controls.
struct NightNoteSection: View {
    @Environment(WeekStore.self) private var week
    @Environment(PlanActivityStore.self) private var activity: PlanActivityStore?
    let night: WeekNight
    @State private var editing = false
    @State private var draft = ""
    @State private var saving = false
    @FocusState private var focused: Bool

    private var canEdit: Bool { NightNote.canEdit(night, today: week.todayDay) }

    var body: some View {
        if canEdit || night.note != nil {
            Section {
                content
            } header: {
                Text("Note")
            } footer: {
                if editing { counter }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if editing {
            TextField("Dinner at Grandma's", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .submitLabel(.done)
                .onChange(of: draft) { _, words in
                    // Return ends the note rather than adding a line, and a paste past the limit keeps its first 120.
                    let oneLine = words.replacingOccurrences(of: "\n", with: " ")
                    let kept = NightNote.clamped(oneLine)
                    if kept != words { draft = kept }
                }
                .accessibilityLabel(String(localized: "Note"))
                .accessibilityHint(String(localized: "Up to \(NightNote.maxLength) characters"))
            Button("Save note", systemImage: "checkmark") { save() }
                .disabled(saving || week.isBuilding)
            Button("Cancel", systemImage: "xmark") { editing = false }
                .tint(.secondary)
        } else if let note = night.note {
            Text(note)
                .font(.foonBody)
                .foregroundStyle(Palette.ink)
            if canEdit {
                Button("Edit note", systemImage: "pencil") { startEditing(night.note) }
                Button("Remove note", systemImage: "trash") { remove() }
                    .tint(Palette.paprika)
                    .disabled(saving || week.isBuilding)
                    .accessibilityHint(String(localized: "Takes the note off this night. It shows in Recent changes with an undo."))
            }
        } else {
            Button("Add a note", systemImage: "note.text.badge.plus") { startEditing(nil) }
                .accessibilityHint(String(localized: "Leave the family a short note on this night"))
        }
    }

    private var counter: some View {
        let left = NightNote.remaining(draft)
        return Text("\(left) characters left")
            .font(.foonCaption)
            .foregroundStyle(left < 10 ? Palette.caution : .secondary)
            .accessibilityLabel(String(localized: "\(left) characters left"))
    }

    private func startEditing(_ note: String?) {
        draft = note ?? ""
        editing = true
        focused = true
    }

    private func save() {
        Task {
            saving = true
            let saved = await week.setNote(draft, nightID: night.id)
            saving = false
            if saved { editing = false }
            await activity?.load()
        }
    }

    private func remove() {
        Task {
            saving = true
            await week.setNote("", nightID: night.id)
            saving = false
            await activity?.load()
        }
    }
}

#Preview("Add, change, remove") {
    NightNotePreview(notes: [nil, "Dinner at Grandma's"])
}

#Preview("Dark") {
    NightNotePreview(notes: [nil, "Nora has practice till 6, so we eat at 6:30"]).preferredColorScheme(.dark)
}

#Preview("Accessibility size") {
    NightNotePreview(notes: ["Nora has practice till 6, so we eat at 6:30"]).dynamicTypeSize(.accessibility2)
}

/// Tonight with each note in turn, and a night that's over.
private struct NightNotePreview: View {
    let notes: [String?]
    @State private var week: WeekStore

    init(notes: [String?]) {
        self.notes = notes
        let client = WeekClient.preview(started: true)
        _week = State(initialValue: WeekStore(householdID: Household.sample.id, client: client))
    }

    var body: some View {
        let today = CalendarDay(Date())
        NavigationStack {
            Form {
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                    NightNoteSection(night: WeekNight(id: UUID(), date: today, effort: .normal, locked: false, attendance: [:],
                                                      note: note))
                }
                NightNoteSection(night: WeekNight(id: UUID(), date: today.adding(days: -1), effort: .normal, locked: false,
                                                  attendance: [:], note: "Dinner at Grandma's"))
            }
            .foonGrouped()
            .navigationTitle("Tonight")
        }
        .environment(week)
        .task { await week.load(settings: HouseholdSettings()) }
    }
}

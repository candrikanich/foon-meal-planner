import SwiftUI

/// Add a member (`member` nil) or edit one. Shows only what the signed-in person may change.
struct MemberEditorView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(LibraryStore.self) private var library: LibraryStore?
    @Environment(\.dismiss) private var dismiss
    let member: Member?
    @State private var draft: MemberDraft
    @State private var isSaving = false
    @State private var confirmingRemoval = false
    @State private var deletingKid = false
    /// The member as this sheet opened on them, which is what the draft started from. `member` follows the store, so a
    /// refresh would make everyone else's changes look like edits here.
    @State private var opened: Member?

    init(member: Member?) {
        self.member = member
        _draft = State(initialValue: member.map(MemberDraft.init) ?? MemberDraft())
        _opened = State(initialValue: member)
    }

    /// The server refuses to make a signed-in adult a kid, since a kid's account can be deleted by a parent (#278).
    private var staysAdult: Bool { opened.map { $0.userID != nil && $0.ageGroup == .adult } ?? false }

    private var scope: HouseholdStore.EditScope {
        member.map(store.editScope(for:)) ?? .everything
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    allergySection

                    Section("Who they are") {
                        TextField("First name", text: $draft.firstName)
                            .disabled(!scope.name)
                        AvatarPicker(selection: $draft.avatar)
                        if scope.identity {
                            Picker("Age", selection: $draft.ageGroup) {
                                Text("Adult").tag(AgeGroup.adult)
                                Text("Kid").tag(AgeGroup.kid)
                            }
                            .pickerStyle(.segmented)
                            .disabled(staysAdult)
                            if staysAdult {
                                Text("Someone who signs in as an adult stays one.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            if draft.ageGroup == .adult {
                                Toggle(isOn: $draft.guardian) {
                                    Text("Parent")
                                    Text("Manages people, allergies and privacy choices")
                                }
                            }
                        }
                    }

                    if scope.planning {
                        Section {
                            Picker("Planning", selection: $draft.role) {
                                Text("Planner").tag(MemberRole.planner)
                                Text("Member").tag(MemberRole.member)
                            }
                        } footer: {
                            Text("Parents manage the family, allergies, and privacy choices. Planners build the week and manage meals.")
                        }

                        Section {
                            Toggle("Eats separately", isOn: $draft.eatsSeparately)
                        } footer: {
                            Text("For babies and toddlers. They aren't asked to rate dinners, and their ratings and me-toos don't count. They still count as home, so allergy flags and serving notes cover them.")
                        }

                        Section("Status") {
                            Picker("Status", selection: $draft.status) {
                                Text("Home").tag(MemberStatus.active)
                                Text("Away").tag(MemberStatus.away)
                            }
                            .pickerStyle(.segmented)
                            if draft.status == .away {
                                Toggle("Return date", isOn: hasReturnDate)
                                if draft.awayUntil != nil {
                                    DatePicker("Back on", selection: returnDate, in: today.date()..., displayedComponents: .date)
                                }
                            }
                        }
                    }

                    if scope.schedule {
                        Section {
                            WeekdayAwayPicker(usuallyAway: $draft.usuallyAway)
                        } header: {
                            Text("Usually home for dinner")
                        } footer: {
                            Text("Each new week starts from this. Tap a day they're usually out, like a work or practice night.")
                        }
                        awayPatternSection
                    }

                    if let member, store.canRemove(member) {
                        Section {
                            Button("Remove from household", role: .destructive) {
                                confirmingRemoval = true
                            }
                            .disabled(isSaving)
                        } footer: {
                            Text("Their ratings and cooking history stay.")
                        }
                    }

                    if let member, store.canDeleteKid(member) {
                        Section {
                            Button("Delete everything about \(member.firstName)", role: .destructive) {
                                deletingKid = true
                            }
                            .disabled(isSaving)
                        } footer: {
                            Text("Deletes their profile and everything Foon keeps about them, now.")
                        }
                    }

                    if let message = store.errorMessage {
                        Section {
                            Text(message).foregroundStyle(.red)
                        }
                    }
                }
                .foonRows()
            }
                .foonGrouped()
            .navigationTitle(member.map { String(localized: "Edit \($0.firstName)", comment: "Member editor title: first name") } ?? String(localized: "Add member"))
            .onAppear {
                store.clearError()
                // Someone past their return date reads as Home everywhere. Only a person who may change status gets this,
                // so nobody else's save carries a status they can't set.
                if scope.planning { draft = draft.settlingReturn(today: today) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(member == nil ? "Add" : "Save") {
                        Task {
                            isSaving = true
                            if await store.save(draft, editing: opened) { dismiss() }
                            isSaving = false
                        }
                    }
                    .disabled(isSaving || draft.validated() == nil)
                }
            }
            .sheet(isPresented: $deletingKid) {
                if let member {
                    DeleteKidView(member: member) { dismiss() }
                }
            }
            .confirmationDialog(
                "Remove \(member?.firstName ?? "")?", isPresented: $confirmingRemoval, titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    guard let member else { return }
                    Task {
                        isSaving = true
                        if await store.remove(member) { dismiss() }
                        isSaving = false
                    }
                }
            } message: {
                Text("They lose access right away. Their ratings and history stay.")
            }
        }
    }

    /// Their allergies, read-only, so editing someone never hides them. They're changed from the profile, by a parent or
    /// the adult themselves.
    @ViewBuilder
    private var allergySection: some View {
        if let member, let allergies = library?.allergies.first(where: { $0.memberID == member.id }),
           !allergies.displayNames.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    ForEach(allergies.displayNames, id: \.self) { name in
                        Chip(text: name, systemImage: "exclamationmark.triangle.fill", tint: Palette.caution)
                    }
                }
            } header: {
                Text("Allergies")
            } footer: {
                Text("Change these from \(member.firstName)'s profile.")
            }
        }
    }

    /// Shared custody and the like. Weeks already started stay as they are, like the usual days.
    @ViewBuilder
    private var awayPatternSection: some View {
        Section {
            Toggle("Away on a repeating schedule", isOn: Binding(
                get: { draft.awayPattern != nil },
                set: { draft.awayPattern = $0 ? AwayPattern(from: today) : nil }
            ))
            if let pattern = draft.awayPattern {
                Picker("How often", selection: Binding(
                    get: { pattern.everyWeeks },
                    set: { draft.awayPattern?.everyWeeks = $0 }
                )) {
                    ForEach(2...4, id: \.self) { Text(AwayPattern.everyWeeksTitle($0)).tag($0) }
                }
                Picker("Which nights", selection: Binding(
                    get: { pattern.days },
                    set: {
                        draft.awayPattern?.days = $0
                        draft.awayPattern = draft.awayPattern?.snapped()
                    }
                )) {
                    Text("The whole week").tag(Set<Int>())
                    Text("Friday to Sunday").tag(AwayPattern.weekend)
                }
                DatePicker(pattern.days == AwayPattern.weekend ? "First weekend" : "First night away", selection: Binding(
                    get: { pattern.from.date() },
                    set: {
                        draft.awayPattern?.from = CalendarDay($0)
                        draft.awayPattern = draft.awayPattern?.snapped()
                    }
                ), displayedComponents: .date)
            }
        } header: {
            Text("Repeating time away")
        } footer: {
            if let next = draft.awayPattern?.nextNight(onOrAfter: today) {
                Text("Next night out: \(DayCardText.dateLabel(for: next)). Each new week starts from this.")
            } else {
                Text("For shared custody and the like: every other week, or every other weekend.")
            }
        }
    }

    /// The household's day, which is what the server starts weeks by.
    private var today: CalendarDay {
        (store.household?.planningSettings ?? HouseholdSettings()).today()
    }

    private var hasReturnDate: Binding<Bool> {
        Binding(
            get: { draft.awayUntil != nil },
            // Tomorrow: back on today is home already, not away.
            set: { draft.awayUntil = $0 ? today.adding(days: 1) : nil }
        )
    }

    private var returnDate: Binding<Date> {
        Binding(
            get: { (draft.awayUntil ?? today).date() },
            set: { draft.awayUntil = CalendarDay($0) }
        )
    }
}

#Preview("Add") {
    let store = HouseholdStore.preview()
    MemberEditorView(member: nil)
        .environment(store)
        .task { await store.load() }
}

#Preview("Edit a kid away at camp") {
    let store = HouseholdStore.preview()
    MemberEditorView(member: Member.sampleFamily[3])
        .environment(store)
        .task { await store.load() }
}

#Preview("A parent editing a kid") {
    let store = HouseholdStore.preview()
    MemberEditorView(member: Member.sampleFamily[4])
        .environment(store)
        .task { await store.load() }
}

@MainActor @ViewBuilder
private func editorWithAllergiesPreview() -> some View {
    let store = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    MemberEditorView(member: Member.sampleFamily[4])
        .environment(store)
        .environment(library)
        .task {
            await store.load()
            await library.load(members: Member.sampleFamily)
        }
}

#Preview("Nora, with her allergy") { editorWithAllergiesPreview() }

#Preview("Nora · Dark") { editorWithAllergiesPreview().preferredColorScheme(.dark) }

#Preview("Nora · AX2") { editorWithAllergiesPreview().dynamicTypeSize(.accessibility2) }

#Preview("Owner editing themselves") {
    let store = HouseholdStore.preview()
    MemberEditorView(member: Member.sampleFamily[0])
        .environment(store)
        .task { await store.load() }
}

/// Seven day chips; a filled chip means home for dinner that weekday.
struct WeekdayAwayPicker: View {
    @Binding var usuallyAway: Set<Int>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(WeekMath.weekdays) { weekday in
                let home = !usuallyAway.contains(weekday.iso)
                Button {
                    if home { usuallyAway.insert(weekday.iso) } else { usuallyAway.remove(weekday.iso) }
                } label: {
                    Text(weekday.shortName())
                        .font(.foonCaption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(home ? Palette.onPaprika : Palette.ink)
                        .background(Capsule().fill(home ? Palette.herb : Palette.cardSurface))
                        .overlay(Capsule().strokeBorder(.quaternary))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(weekday.name())
                .accessibilityValue(home ? String(localized: "Home") : String(localized: "Out"))
                .accessibilityAddTraits(.isToggle)
                .accessibilityHint(String(localized: "Toggles whether they're usually home this day"))
            }
        }
        .padding(.vertical, 4)
    }
}

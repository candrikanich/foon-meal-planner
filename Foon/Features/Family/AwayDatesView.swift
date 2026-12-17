import SwiftUI

/// Away dates (docs/spec.md → Away dates): when the whole household is away, planners; and when one person is, the person,
/// a parent for their kids, or a planner for anyone (#404). Everyone in the household can see what's coming up.
struct AwayDatesView: View {
    @Environment(HouseholdStore.self) private var store
    /// For naming what comes off the week showing; the wording covers other weeks.
    @Environment(WeekStore.self) private var week: WeekStore?
    @State private var first = Date.now
    @State private var last = Date.now
    /// Who the new dates are for: nil is everyone, which only a planner can pick.
    @State private var who: UUID?
    @State private var confirmingAdd = false
    @State private var isSaving = false

    private var settings: HouseholdSettings { store.household?.planningSettings ?? HouseholdSettings() }
    private var dates: [AwayDates] { settings.awayDates(endingOnOrAfter: today) }
    /// The household's day, which is what the server clears nights by, wherever this device is.
    private var today: CalendarDay { settings.today() }
    private var errorMessage: String? { store.errorMessage ?? store.memberAway.errorMessage }

    private var choices: [Member] { store.membersWithAwayDatesTheyCanSet }
    private var canSetEveryones: Bool { store.isPlanner }
    private var people: [(away: MemberAway, member: Member)] {
        MemberAway.upcoming(store.memberAway.stretches, members: store.members, today: today)
    }
    private var chosenPerson: Member? { choices.first { $0.id == who } }

    private var chosen: AwayDates {
        let (from, to) = (CalendarDay(first), CalendarDay(last))
        return AwayDates(from: from, to: max(from, to))
    }

    var body: some View {
        Form {
            Group {
                // The screen's intro, as plain text: in the section header it read as part of the heading.
                Section {
                    Text("Leave those nights out of the plan.")
                        .font(.foonBody)
                        .foregroundStyle(Color.secondary)
                        .listRowBackground(Color.clear)
                }

                if !dates.isEmpty {
                    Section("Everyone") {
                        ForEach(dates) { stretch in
                            row(stretch.summary(today: today), removable: canSetEveryones) {
                                await store.removeAwayDates(stretch)
                            }
                        }
                    }
                }

                if !people.isEmpty {
                    Section("People") {
                        ForEach(people, id: \.away.id) { entry in
                            let mayEdit = choices.contains { $0.id == entry.member.id }
                            row(entry.away.summary(for: entry.member, today: today), removable: mayEdit) {
                                await store.memberAway.remove(entry.away, for: entry.member)
                            }
                        }
                    }
                }

                if canSetEveryones || !choices.isEmpty { addSection }

                if let message = errorMessage {
                    Section { Text(message).foregroundStyle(.red) }
                }
            }
            .foonRows()
        }
            .foonGrouped()
        .navigationTitle("Away dates")
        .onChange(of: first) { _, first in
            last = AwayDates.clampedLast(CalendarDay(last), first: CalendarDay(first)).date()
        }
        .onAppear {
            store.clearError()
            store.memberAway.clearError()
            first = today.date()
            last = first
            who = canSetEveryones ? nil : (choices.first { $0.id == store.me?.id } ?? choices.first)?.id
        }
        .confirmationDialog(confirmationTitle, isPresented: $confirmingAdd, titleVisibility: .visible) {
            Button("Mark as away") {
                let (chosen, person) = (chosen, chosenPerson)
                Task {
                    await save {
                        if let person { await store.memberAway.add(chosen, for: person) } else { await store.addAwayDates(chosen) }
                    }
                }
            }
        } message: {
            if let person = chosenPerson {
                Text(MemberAway.confirmation(chosen, for: person, today: today))
            } else {
                Text(chosen.confirmation(today: today, week: week?.week?.nights ?? []))
            }
        }
    }

    private var addSection: some View {
        Section {
            Picker("Who's away", selection: $who) {
                if canSetEveryones { Text("Everyone").tag(UUID?.none) }
                ForEach(choices) { member in
                    Text(member.firstName).tag(UUID?.some(member.id))
                }
            }
            DatePicker("First night away", selection: $first, in: today.date()..., displayedComponents: .date)
            DatePicker("Last night away", selection: $last, in: lastNightRange, displayedComponents: .date)
            Button("Add away dates", systemImage: "airplane") { confirmingAdd = true }
                .tint(Palette.paprika)
                .disabled(isSaving)
        } header: {
            Text("Add away dates")
        } footer: {
            if let person = chosenPerson {
                Text("\(person.firstName) shows as out on those nights: not asked about dinner, and left off allergy checks and Build my week. Dinners stay planned.")
            } else {
                Text("Foon won't plan dinners for those nights, add them to the list, or send reminders about them. Everyone shows as out, and you'll see Away on This Week.")
            }
        }
    }

    private func row(_ title: String, removable: Bool, remove: @escaping () async -> Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            if removable {
                Button("Remove", systemImage: "xmark.circle") {
                    Task { await save(remove) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .tint(.secondary)
                .disabled(isSaving)
                .accessibilityLabel(String(localized: "Remove \(title)"))
            }
        }
    }

    private var confirmationTitle: String {
        let summary = chosen.summary(today: today)
        return chosenPerson.map { String(localized: "Mark \($0.firstName) as away \(summary)?") }
            ?? String(localized: "Mark \(summary) as away?")
    }

    private var lastNightRange: ClosedRange<Date> {
        first...CalendarDay(first).adding(days: AwayDates.longestSpanDays).date()
    }

    private func save(_ work: () async -> Bool) async {
        isSaving = true
        defer { isSaving = false }
        _ = await work()
    }
}

private let previewDates = AwayDates(from: CalendarDay(year: 2026, month: 12, day: 20), to: CalendarDay(year: 2026, month: 12, day: 27))

private var previewHousehold: Household {
    var settings = HouseholdSettings()
    settings.awayDates = [previewDates]
    var household = Household.sample
    household.settings = settings
    return household
}

private var previewStretches: [MemberAway] {
    let family = Member.sampleFamily
    return [
        MemberAway(id: UUID(), memberID: family[1].id, nights: AwayDates(from: CalendarDay(year: 2026, month: 12, day: 16),
                                                                         to: CalendarDay(year: 2026, month: 12, day: 18))),
        MemberAway(id: UUID(), memberID: family[4].id, nights: previewDates)
    ]
}

#Preview("Planner, with dates") {
    let store = HouseholdStore.preview(household: previewHousehold, members: Member.sampleFamily, memberAway: previewStretches)
    NavigationStack { AwayDatesView() }
        .environment(store)
        .task { await store.load() }
}

#Preview("Adult who doesn't plan") {
    var family = Member.sampleFamily
    family[1] = .fixture(id: family[1].id, firstName: "Ben", avatar: "🐻", guardian: true, userID: .previewUser)
    var household = previewHousehold
    household.owner = UUID()
    let store = HouseholdStore.preview(household: household, members: family, memberAway: previewStretches)
    return NavigationStack { AwayDatesView() }
        .environment(store)
        .task { await store.load() }
}

#Preview("None yet") {
    let store = HouseholdStore.preview()
    NavigationStack { AwayDatesView() }
        .environment(store)
        .task { await store.load() }
}

#Preview("Dark, largest text") {
    let store = HouseholdStore.preview(household: previewHousehold, members: Member.sampleFamily, memberAway: previewStretches)
    NavigationStack { AwayDatesView() }
        .environment(store)
        .task { await store.load() }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility2)
}

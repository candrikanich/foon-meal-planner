import SwiftUI

/// Cooked-ahead dinners with their dates. Everyone in the family keeps it up; planners plan a night from it in Swap.
struct FreezerView: View {
    @Environment(FreezerStore.self) private var freezer
    @Environment(LibraryStore.self) private var library
    @Environment(HouseholdStore.self) private var household
    @State private var adding = false

    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }
    private var today: CalendarDay { CalendarDay(.now, calendar: settings.dayCalendar) }

    var body: some View {
        List {
            Group {
                if let message = freezer.errorMessage {
                    Text(message).font(.callout).foregroundStyle(.red)
                }
                Section {
                    if freezer.inTheFreezer.isEmpty {
                        Text(freezer.hasLoaded ? "Nothing in the freezer yet. Cooked extra? Add it so it gets eaten."
                                               : "Loading what's in the freezer…")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(freezer.inTheFreezer) { item in
                        HStack(alignment: .top) {
                            row(item)
                                .accessibilityAction(named: Text("Used up")) { change(.used, item) }
                                .accessibilityAction(named: Text("Toss")) { change(.archived, item) }
                                .accessibilityActions { if item.portions != nil { Button("Use one") { useOne(item) } } }
                            Spacer(minLength: Spacing.s)
                            // The frame's "Use", in the app's words: the swipe and the menu stay for Toss.
                            VStack(alignment: .trailing, spacing: Spacing.xs) {
                                if item.portions != nil {
                                    Button("Use one") { useOne(item) }
                                        .accessibilityLabel("Use one portion of \(item.mealName)")
                                }
                                Button("Used up") { change(.used, item) }
                                    .accessibilityLabel("Mark \(item.mealName) used up")
                            }
                            .font(.foonCaption)
                            .buttonStyle(.borderless)
                            .tint(Palette.paprika)
                        }
                            .swipeActions(edge: .leading) {
                                Button("Used up", systemImage: "checkmark") { change(.used, item) }.tint(Palette.herb)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Toss", systemImage: "archivebox") { change(.archived, item) }.tint(Palette.caution)
                            }
                            .contextMenu {
                                if item.portions != nil { Button("Use one", systemImage: "minus.circle") { useOne(item) } }
                                Button("Used up", systemImage: "checkmark") { change(.used, item) }
                                Button("Toss", systemImage: "archivebox") { change(.archived, item) }
                            }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Good dinners, already started.").font(.foonBody).foregroundStyle(.secondary).textCase(nil)
                        Text("In the freezer")
                    }
                } footer: {
                    Text("Oldest first. Planners see these in Swap, with allergy flags for whoever's home that night.")
                }
                if !freezer.planned(today: today).isEmpty {
                    Section("Planned") {
                        ForEach(freezer.planned(today: today)) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                row(item)
                                if let night = item.plannedOn {
                                    Text("Planned for \(DayCardText.dateLabel(for: night))")
                                        .font(.foonCaption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !freezer.gone(today: today).isEmpty {
                    Section("Used up or tossed") {
                        ForEach(freezer.gone(today: today)) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    row(item)
                                    if let night = item.plannedOn {
                                        Text("Was on the plan for \(DayCardText.dateLabel(for: night))")
                                            .font(.foonCaption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                Spacer()
                                // One that was on a night comes back by changing that night; the server refuses otherwise.
                                if item.plannedOn == nil {
                                    Button("Put back") { change(.in, item) }
                                        .font(.foonCaption)
                                        .buttonStyle(.borderless)
                                        .tint(Palette.paprika)
                                        .accessibilityLabel("Put \(item.mealName) back in the freezer")
                                }
                            }
                        }
                    }
                }
            }
            .foonRows()
        }
            .foonGrouped()
        .navigationTitle("Freezer stash")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add", systemImage: "plus") { adding = true }
            }
        }
        .refreshable { await loadBoth() }
        .sheet(isPresented: $adding) { FreezerAddSheet() }
        .task { await loadBoth() }
    }

    /// The freezer first, since it can hold a dish the library hasn't read, and a row's note says pulling down fixes that.
    private func loadBoth() async {
        await freezer.load()
        if library.needsFullLoad(holding: freezer.items.map(\.mealID)) {
            await library.load(members: household.members)
        }
    }

    private func row(_ item: FreezerItem) -> some View {
        let meal = library.meal(item.mealID)
        let flags = meal.map { dish in
            AllergyMatcher.flags(ingredients: ShoppingLines.lines(for: dish, library: library.meals).map(\.name),
                                 members: library.allergies)
        } ?? []
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(item.mealName).font(.foonHeadline).foregroundStyle(Palette.ink)
            if item.state == .in {
                Text(FreezerStash.portionsText(item.portions)).font(.foonCaption).foregroundStyle(Palette.ink)
            }
            Text(FreezerStash.madeText(item.madeOn, today: today)).font(.foonCaption).foregroundStyle(.secondary)
            ForEach(flags, id: \.summary) { flag in
                Chip(text: flag.summary, systemImage: "exclamationmark.triangle.fill", tint: Palette.caution)
            }
            if let note = FreezerStash.allergyUnknownNote(for: meal, isLoading: library.lookup.isWaiting) {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.foonCaption)
                    .foregroundStyle(Palette.caution)
            }
            if let meal, let note = AllergyMatcher.uncheckedNote(meal: meal, library: library.meals,
                                                                 members: library.allergies) {
                Label(note, systemImage: "questionmark.circle")
                    .font(.foonCaption)
                    .foregroundStyle(Palette.caution)
            }
            if item.state == .in, let note = FreezerStash.notOfferedNote(for: meal) {
                Text(note).font(.foonCaption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func change(_ state: FreezerItem.State, _ item: FreezerItem) {
        Task { await freezer.setState(state, item: item) }
    }

    private func useOne(_ item: FreezerItem) {
        Task { await freezer.usePortion(of: item) }
    }
}

/// Which dish and when it was made. The date runs up to today on the household's calendar, as the server checks it.
struct FreezerAddSheet: View {
    @Environment(FreezerStore.self) private var freezer
    @Environment(LibraryStore.self) private var library
    @Environment(HouseholdStore.self) private var household
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var madeOn = Date.now
    @State private var saving = false
    @State private var portionsText = ""

    private var entry: FreezerStash.PortionsEntry { FreezerStash.PortionsEntry(portionsText) }

    private var calendar: Calendar { (household.household?.planningSettings ?? HouseholdSettings()).dayCalendar }

    private var meals: [LibraryMeal] {
        let inRotation = library.meals.filter(\.status.isInRotation).sorted { $0.name < $1.name }
        return search.isEmpty ? inRotation : inRotation.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let message = freezer.errorMessage {
                        Text(message).font(.callout).foregroundStyle(.red)
                    }
                    Section {
                        DatePicker("Made on", selection: $madeOn, in: ...Date.now, displayedComponents: .date)
                            .environment(\.calendar, calendar)
                            .environment(\.timeZone, calendar.timeZone)
                        TextField("Portions", text: $portionsText, prompt: Text("Optional"))
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                        if entry.isInvalid {
                            Label("Use a number from 1 to 99, or leave it blank for some.", systemImage: "exclamationmark.circle")
                                .font(.foonCaption)
                                .foregroundStyle(Palette.caution)
                        }
                    } footer: {
                        Text("How many dinners' worth are in the bag? Leave it blank if you're not sure.")
                    }
                    Section("Which dish?") {
                        if meals.isEmpty { Text("No dishes match. Add it to your library first.").foregroundStyle(.secondary) }
                        ForEach(meals) { meal in
                            Button(meal.name) { Task { await add(meal) } }
                                .tint(Palette.ink)
                                .disabled(entry.isInvalid)
                                .accessibilityHint("Adds it to the freezer")
                        }
                    }
                }
                .foonRows()
            }
                .foonGrouped()
            .searchable(text: $search, prompt: Text("Search your meals"))
            .disabled(saving)
            .navigationTitle("Add to the freezer")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 440)
        #endif
    }

    private func add(_ meal: LibraryMeal) async {
        saving = true
        defer { saving = false }
        let made = CalendarDay(madeOn, calendar: calendar)
        if await freezer.add(mealID: meal.id, madeOn: made, portions: entry.portions) { dismiss() }
    }
}

#Preview("Add") { addPreview() }
#Preview("Add · Dark") { addPreview().preferredColorScheme(.dark) }
#Preview("Add · AX2") { addPreview().dynamicTypeSize(.accessibility2) }

@MainActor
private func addPreview() -> some View {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    return FreezerAddSheet()
        .environment(household)
        .environment(library)
        .environment(FreezerStore(householdID: Household.sample.id, client: .preview))
        .task {
            await household.load()
            await library.load(members: Member.sampleFamily)
        }
}

#Preview("Freezer") { freezerPreview() }
#Preview("Freezer · Dark") { freezerPreview().preferredColorScheme(.dark) }
#Preview("Freezer · AX2") { freezerPreview().dynamicTypeSize(.accessibility2) }

@MainActor
private func freezerPreview() -> some View {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    return NavigationStack { FreezerView() }
        .environment(household)
        .environment(library)
        .environment(FreezerStore(householdID: Household.sample.id, client: .preview))
        .task { await household.load() }
}

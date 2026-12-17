import SwiftUI

/// Dinner jobs (docs/spec.md → Dinner jobs): which helper jobs the household uses, and who takes turns. Off until a planner
/// picks one. Planners only; each toggle changes only itself on the server, so two planners can't undo each other.
struct DinnerJobsView: View {
    @Environment(HouseholdStore.self) private var store
    /// For tonight's turns, read the way This Week works them out. Without a week there's no Tonight to show.
    @Environment(WeekStore.self) private var week: WeekStore?
    @Environment(DinnerStore.self) private var dinner: DinnerStore?
    @State private var isSaving = false

    private var settings: DinnerJobSettings { store.household?.planningSettings.dinnerJobs ?? DinnerJobSettings() }
    private var eligible: [Member] { store.visibleMembers.filter { !$0.eatsSeparately } }

    var body: some View {
        Form {
            Group {
                // The screen's intro, as plain text: in the section header it read as part of the heading.
                Section {
                    Text("Small jobs, shared fairly.")
                        .font(.foonBody)
                        .foregroundStyle(Color.secondary)
                        .listRowBackground(Color.clear)
                }

                tonightSection

                Section {
                    ForEach(DinnerJob.allCases, id: \.self) { job in
                        Toggle(job.title, isOn: Binding(
                            get: { settings.jobs.contains(job) },
                            set: { isOn in save { await store.setDinnerJob(job, isOn: isOn) } }
                        ))
                    }
                } header: {
                    Text("Which jobs")
                } footer: {
                    Text("Foon takes turns among whoever's home each night, and whoever's cooking gets the night off. Nobody checks anything off, and Foon doesn't keep score.")
                }

                if !settings.jobs.isEmpty {
                    Section {
                        Picker("Takes turns", selection: Binding(
                            get: { settings.rotation },
                            set: { rotation in save { await store.setDinnerJobRotation(rotation) } }
                        )) {
                            ForEach(DinnerRotation.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    } header: {
                        Text("How it rotates")
                    } footer: {
                        switch settings.rotation {
                        case .night:
                            Text("Someone new each night.")
                        case .week:
                            Text("Each job stays with one person all week, then moves on to the next. If they can't be there, someone else covers that night.")
                        }
                    }

                    Section {
                        ForEach(eligible) { member in
                            Toggle(isOn: Binding(
                                get: { !settings.leftOut.contains(member.id) },
                                set: { isIn in save { await store.setDinnerJobPerson(member.id, isIn: isIn) } }
                            )) {
                                Label { Text(member.firstName) } icon: { MemberAvatar(member: member, size: 28) }
                            }
                        }
                    } header: {
                        Text("Who takes turns")
                    } footer: {
                        if store.visibleMembers.contains(where: \.eatsSeparately) {
                            Text("Someone who eats separately isn't in the rotation.")
                        }
                    }
                }

                if let message = store.errorMessage {
                    Section { Text(message).foregroundStyle(.red) }
                }
            }
            .foonRows()
        }
            .foonGrouped()
        .disabled(isSaving)
        .navigationTitle("Dinner jobs")
        .onAppear { store.clearError() }
    }

    /// Who has which job tonight: nothing stored, so it's the same answer This Week gives.
    @ViewBuilder private var tonightSection: some View {
        if let week, let tonight = week.week?.nights.first(where: { $0.date == week.todayDay }) {
            let household = store.household?.planningSettings ?? HouseholdSettings()
            let members = store.visibleMembers
            let rows = DinnerJobs.rows(
                for: tonight,
                in: DinnerJobs.forWeek(nights: week.week?.nights ?? [], settings: settings, members: members,
                                       claims: dinner?.claims ?? [], away: household.awayDates, today: week.todayDay),
                members: members, today: week.todayDay)
            if !rows.isEmpty {
                Section {
                    DinnerJobRows(rows: rows, candidates: DinnerJobs.candidates(for: tonight, members: members),
                                  canPlan: store.isPlanner) { job, member in
                        Task { await week.setJobPick(job, to: member, nightID: tonight.id) }
                    }
                } header: {
                    Text("Tonight")
                } footer: {
                    if store.isPlanner {
                        Text("Tap a job to pick someone else for tonight only. The turns carry on after it.")
                    } else {
                        Text("Can't do it tonight? Just trade. Foon doesn't keep score.")
                    }
                }
            }
        }
    }

    private func save(_ write: @escaping @MainActor () async -> Bool) {
        isSaving = true
        Task {
            _ = await write()
            isSaving = false
        }
    }
}

#Preview("Off") {
    let store = HouseholdStore.preview()
    NavigationStack { DinnerJobsView() }
        .environment(store)
        .task { await store.load() }
}

#Preview("Two jobs") {
    dinnerJobsPreview()
}

#Preview("Dark") {
    dinnerJobsPreview().preferredColorScheme(.dark)
}

#Preview("Largest text") {
    dinnerJobsPreview().dynamicTypeSize(.accessibility2)
}

@MainActor private func dinnerJobsPreview() -> some View {
    var settings = HouseholdSettings()
    settings.dinnerJobs = DinnerJobSettings(jobs: [.setTable, .dishes], leftOut: [Member.sampleFamily[2].id])
    var household = Household.sample
    household.settings = settings
    let store = HouseholdStore.preview(household: household)
    return NavigationStack { DinnerJobsView() }
        .environment(store)
        .task { await store.load() }
}

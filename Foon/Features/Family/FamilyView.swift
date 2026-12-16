import SwiftUI

struct FamilyView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(DinnerStore.self) private var dinner
    @Environment(LibraryStore.self) private var library
    @State private var addingMember = false
    @State private var editingRhythm = false
    @State private var renaming = false
    @State private var confirmingSignOutEverywhere = false
    @State private var deletingAccount = false
    @State private var deletingHousehold = false
    @State private var exportURL: URL?
    @State private var allergyAlerts: AllergyAlertsModel?
    @State private var emailPreferences: EmailPreferencesModel?
    @State private var testErrorResult: String?

    private var isOwner: Bool { store.household?.owner == store.userID }

    private var canPlan: Bool { LibraryStore.canEdit(me: store.me, isOwner: isOwner) }

    private var accountDeletion: AccountDeletion {
        .outcome(household: store.household, me: store.me, userID: store.userID)
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let household = store.household {
                        Section {
                            HStack(spacing: Spacing.m) {
                                Text(household.emoji ?? "🏡").font(.largeTitle).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: Spacing.xs) {
                                    Text(household.name).font(.foonTitle).foregroundStyle(Palette.ink)
                                    if isOwner { SubscriptionHeaderLine() }
                                }
                            }
                            .accessibilityElement(children: .combine)
                            if store.canRenameHousehold {
                                Button("Edit household", systemImage: "pencil") { renaming = true }
                            }
                        }
                        if isOwner, store.isUnsharedSample {
                            Section {
                                Button("Start your real family", systemImage: "house") { deletingHousehold = true }
                            } footer: {
                                Text("This is the sample family. Delete it and set up your own; you keep your account.")
                            }
                        }
                    }

                    AgreementCardsSection()

                    FamilyStatsSection(stats: store.stats)

                    if let household = store.household {
                        Section {
                            NavigationLink {
                                YearRecapView(year: YearRecap.familyYear(today: household.planningSettings.today()))
                            } label: {
                                Label("Your year in dinners", systemImage: "book.pages")
                            }
                            NavigationLink {
                                DinnerMemoriesView()
                            } label: {
                                Label("Dinner memories", systemImage: "photo.on.rectangle")
                            }
                        }
                    }

                    if store.isPlanner { EngagementSection(rows: store.engagement) }

                    Section("Your family") {
                        ForEach(store.visibleMembers) { member in
                            NavigationLink {
                                MemberDetailView(memberID: member.id)
                            } label: {
                                MemberRow(member: member, isYou: member.userID == store.userID,
                                          invited: store.invitedMemberIDs.contains(member.id))
                            }
                        }
                    }

                    if canPlan {
                        Section {
                            Button("Rhythm and planning mix") { editingRhythm = true }
                        } footer: {
                            Text("When you plan, when the week starts, dinner time, and what goes in a week.")
                        }
                    }

                    if canPlan || store.canManagePeople || !store.membersWithAwayDatesTheyCanSet.isEmpty {
                        Section {
                            if canPlan || !store.membersWithAwayDatesTheyCanSet.isEmpty {
                                NavigationLink {
                                    AwayDatesView()
                                } label: {
                                    LabeledContent("Away dates", value: awaySummary)
                                }
                            }
                            // A person's usual schedule is theirs or a parent's to change.
                            if store.canManagePeople {
                                NavigationLink("Saved schedules") { AttendanceTemplatesView() }
                            }
                        } header: {
                            Text("Trips and seasons")
                        } footer: {
                            Text("Mark when everyone's away, or just one person, and switch everyone's usual nights home when the season changes.")
                        }
                    }

                    if canPlan {
                        Section {
                            NavigationLink {
                                KitchenView()
                            } label: {
                                LabeledContent("Kitchen", value: kitchenSummary)
                            }
                        } footer: {
                            Text("What you have to cook with, and when to start.")
                        }

                        Section {
                            NavigationLink {
                                FoodRulesView()
                            } label: {
                                LabeledContent("Food rules", value: foodRulesSummary)
                            }
                        } footer: {
                            Text("What your household skips, and when.")
                        }

                        Section {
                            NavigationLink {
                                DinnerJobsView()
                            } label: {
                                LabeledContent("Dinner jobs", value: dinnerJobsSummary)
                            }
                        } footer: {
                            Text("Optional helper jobs that rotate among whoever's home.")
                        }
                    }

                    if store.canManagePeople, let allergyAlerts { AllergyAlertsSection(model: allergyAlerts) }

                    ReminderSettingsSection()

                    // Adults only: kids never get email (the server refuses them too).
                    if store.me?.ageGroup == .adult, let emailPreferences {
                        EmailPreferencesSection(model: emailPreferences)
                    }

                    // Only planners change effort, so only they get the calendar's suggestions.
                    if canPlan { CalendarSettingsSection() }

                    Section {
                        NavigationLink("Plan activity") { PlanActivityView() }
                    } footer: {
                        Text("Who changed what on the plan, so two planners don't confuse each other.")
                    }

                    ShowTipsAgainSection()

                    #if DEBUG || FOON_QA
                    Section {
                        NavigationLink { DesignGallery() } label: { Text(verbatim: "Design gallery") }
                    } footer: {
                        Text(verbatim: "Foon QA only: every color, type style and component in the app.")
                    }
                    Section {
                        Button {
                            testErrorResult = CrashReporting.sendTestError().map { "Sent report \($0.prefix(8))." }
                                ?? "This build doesn't send reports."
                        } label: { Text(verbatim: "Send a test error") }
                    } footer: {
                        Text(verbatim: testErrorResult
                             ?? "Foon QA only: sends one error to Sentry to check that reports arrive.")
                    }
                    #endif

                    // Family order, not a ranking: credit, not a leaderboard.
                    let cooks = Dictionary(dinner.cookTally.map { ($0.memberID, $0) }, uniquingKeysWith: { first, _ in first })
                    let cooking = store.visibleMembers.filter { cooks[$0.id] != nil }
                    if !cooking.isEmpty {
                        Section {
                            ForEach(cooking) { member in
                                if let tally = cooks[member.id] {
                                    HStack(spacing: Spacing.m) {
                                        MemberAvatar(member: member)
                                        Text(member.firstName).font(.body.weight(.medium))
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: Spacing.xxs) {
                                            Text(tally.dinnersTitle)
                                            if tally.thanks > 0 {
                                                Text(tally.thanksTitle)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        } header: {
                            Text("Cooked this month")
                        } footer: {
                            Text("From the dinners logged after each meal. Tap Thanks, chef on This Week to say so.")
                        }
                    }
                    SubscriptionSection()

                    Section {
                        NavigationLink("What Foon keeps") { PrivacySummaryView() }
                        Link("Privacy Policy", destination: FoonLinks.privacy)
                            .accessibilityHint("Opens Foon's privacy policy on the web")
                        Link("Consumer Health Data Policy", destination: FoonLinks.consumerHealthData)
                            .accessibilityHint("Opens Foon's policy for allergy information on the web")
                        if store.canExport {
                            ExportButton(exportURL: $exportURL)
                        }
                        if isOwner {
                            Button("Delete household", role: .destructive) { deletingHousehold = true }
                        }
                        Button(accountDeletion.buttonTitle, role: .destructive) { deletingAccount = true }
                    } header: {
                        Text("Your data")
                    } footer: {
                        if let message = store.errorMessage {
                            Text(message).foregroundStyle(.red)
                        } else if isOwner {
                            Text("Delete household erases it for everyone and keeps your account. Deleting your account also deletes the household. Neither can be undone.")
                        } else if store.isPlanner {
                            Text("Export saves the household's meals, plans, lists, and family as a file. Deleting your account can't be undone.")
                        } else if store.canExport {
                            Text("Export saves what you can see in the household as a file, with your kids' reminders and hidden comments. Deleting your account can't be undone.")
                        } else {
                            Text("Deleting your account can't be undone.")
                        }
                    }

                    Section {
                        Button("Sign out") {
                            Task { await session.signOut() }
                        }
                        Button("Sign out of all devices", role: .destructive) {
                            confirmingSignOutEverywhere = true
                        }
                    } footer: {
                        if let message = session.errorMessage {
                            Text(message).foregroundStyle(.red)
                        } else {
                            Text("Use this if a phone is lost or shared. Every device, this one included, signs out right away.")
                        }
                    }

                    if let backend = BackendLabel.current {
                        Section {} footer: {
                            Text("Test build: \(backend) · \(AppVersion.client)")
                        }
                    }
                }
                .foonRows()
            }
                .foonGrouped()
            .refreshable {
                await store.load()
                await allergyAlerts?.load()
                await emailPreferences?.load()
                await loadDinners()
                await store.loadStats()
                await store.loadEngagement()
            }
            // Waits for the household, so the tally uses its time zone (the store's calendar is shared with This Week).
            .task(id: store.household?.id) { await loadDinners() }
            .task(id: store.household?.id) { await store.loadStats() }
            .task(id: store.household?.id) { await loadAllergyAlerts() }
            .task(id: store.household?.id) { await loadEmailPreferences() }
            // Again once the first allergy is saved (on someone's profile), which turns them on.
            .onChange(of: library.allergies.isEmpty) { Task { await allergyAlerts?.load() } }
            // Again when someone becomes a planner or stops being one, so it never shows to someone who can't plan.
            .task(id: store.isPlanner ? store.household?.id : nil) { await store.loadEngagement() }
            .navigationTitle("Family")
            .navigationSubtitle("A place for everyone at the table")
            .toolbar {
                if store.canManagePeople {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add member", systemImage: "person.badge.plus") {
                            addingMember = true
                        }
                    }
                }
            }
            .confirmationDialog(
                "Sign out of all devices?", isPresented: $confirmingSignOutEverywhere, titleVisibility: .visible
            ) {
                Button("Sign out everywhere", role: .destructive) {
                    Task { _ = await session.signOutEverywhere() }
                }
            } message: {
                Text("Foon signs out on every phone, tablet, and Mac using your account, including this one.")
            }
            .sheet(isPresented: $deletingAccount) { DeleteAccountView() }
            .sheet(isPresented: $deletingHousehold) { DeleteHouseholdView() }
            .sheet(isPresented: $addingMember) { MemberEditorView(member: nil) }
            .sheet(isPresented: $editingRhythm) { HouseholdRhythmView(store: store) }
            .sheet(isPresented: $renaming) {
                if let household = store.household { RenameHouseholdView(household: household) }
            }
        }
    }

    private var awaySummary: String {
        guard let settings = store.household?.planningSettings else { return String(localized: "None") }
        let today = settings.today()
        let everyones = settings.awayDates(endingOnOrAfter: today)
        let people = MemberAway.upcoming(store.memberAway.stretches, members: store.members, today: today)
        switch everyones.count + people.count {
        case 0: return String(localized: "None")
        case 1: return everyones.first?.summary(today: today) ?? people[0].away.summary(for: people[0].member, today: today)
        case let count: return String(localized: "\(count) coming up")
        }
    }

    private var dinnerJobsSummary: String {
        let count = store.household?.planningSettings.dinnerJobs.jobs.count ?? 0
        switch count {
        case 0: return String(localized: "Off", comment: "Family: the household doesn't use dinner jobs")
        case 1: return String(localized: "1 job", comment: "Family: how many dinner jobs the household uses")
        default: return String(localized: "\(count) jobs", comment: "Family: how many dinner jobs the household uses")
        }
    }

    private var foodRulesSummary: String {
        let count = store.household?.planningSettings.foodRuleCount ?? 0
        switch count {
        case 0: return String(localized: "None", comment: "Family: the household has no food rules")
        case 1: return String(localized: "1 rule", comment: "Family: how many food rules the household has")
        default: return String(localized: "\(count) rules", comment: "Family: how many food rules the household has")
        }
    }

    private var kitchenSummary: String {
        let missing = store.household?.planningSettings.missingEquipment.count ?? 0
        switch missing {
        case 0: return String(localized: "Everything", comment: "Family: the household has all the kitchen equipment")
        case 1: return String(localized: "1 thing missing", comment: "Family: kitchen equipment the household lacks")
        default: return String(localized: "\(missing) things missing", comment: "Family: kitchen equipment the household lacks")
        }
    }

    private func loadAllergyAlerts() async {
        guard let household = store.household else {
            allergyAlerts = nil
            return
        }
        let model = AllergyAlertsModel(householdID: household.id, client: store.client)
        allergyAlerts = model
        await model.load()
    }

    private func loadEmailPreferences() async {
        guard store.household != nil else {
            emailPreferences = nil
            return
        }
        let model = EmailPreferencesModel(client: store.client)
        emailPreferences = model
        await model.load()
    }

    private func loadDinners() async {
        guard let household = store.household else { return }
        await dinner.load(settings: household.planningSettings)
    }
}

struct MemberRow: View {
    @Environment(HouseholdStore.self) private var store
    let member: Member
    let isYou: Bool
    var invited = false

    var body: some View {
        HStack(spacing: Spacing.m) {
            MemberAvatar(member: member)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.s) {
                    Text(member.firstName).font(.foonHeadline).foregroundStyle(Palette.ink)
                    if isYou {
                        Text("You").font(.foonCaption).foregroundStyle(.secondary)
                    }
                    if member.guardian {
                        Chip(text: String(localized: "Parent"), tint: Palette.paprika)
                    }
                }
                Text(details)
                    .font(.foonBody)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        let today = (store.household?.planningSettings ?? HouseholdSettings()).today()
        return ([member.ageTitle, member.roleTitle, member.statusTitle(today: today)]
                + (invited ? [String(localized: "Invite sent")] : [])).joined(separator: " · ")
    }
}

#Preview("Parent") {
    let store = HouseholdStore.preview()
    FamilyView()
        .environment(store)
        .environment(SessionStore(auth: .preview()))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .environment(PlanActivityStore(householdID: Household.sample.id, client: .preview(started: true)))
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .task { await store.load() }
}

#Preview("Parent, dark") {
    let store = HouseholdStore.preview()
    FamilyView()
        .environment(store)
        .environment(SessionStore(auth: .preview()))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .environment(PlanActivityStore(householdID: Household.sample.id, client: .preview(started: true)))
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .preferredColorScheme(.dark)
        .task { await store.load() }
}

#Preview("Parent, accessibility size") {
    let store = HouseholdStore.preview()
    FamilyView()
        .environment(store)
        .environment(SessionStore(auth: .preview()))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .environment(PlanActivityStore(householdID: Household.sample.id, client: .preview(started: true)))
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .dynamicTypeSize(.accessibility2)
        .task { await store.load() }
}

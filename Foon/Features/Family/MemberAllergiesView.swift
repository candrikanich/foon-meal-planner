import SwiftUI

/// Adds or changes one person's allergies, with onboarding's chips and its one consent sentence: a parent for anyone,
/// or an adult who isn't a parent for themselves (#285).
struct MemberAllergiesView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    let member: Member
    let ownProfile: Bool
    @State private var model: AllergyEditorModel
    @State private var agreeingOwn = false

    init(member: Member, ownProfile: Bool = false, household: HouseholdClient, library: LibraryClient) {
        self.member = member
        self.ownProfile = ownProfile
        _model = State(initialValue: AllergyEditorModel(memberID: member.id, householdID: member.householdID,
                                                        ownProfile: ownProfile, household: household, library: library))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Group {
                    switch model.phase {
                    case .loading:
                        ProgressView()
                    case .failed:
                        Section {
                            if ownProfile {
                                Text("Couldn't load your allergies. Check your connection and try again.")
                            } else {
                                Text("Couldn't load \(member.firstName)'s allergies. Check your connection and try again.")
                            }
                            Button("Try again") { Task { await model.load() } }
                        }
                    case .ready:
                        if model.waitsForHouseholdConsent {
                            Section {
                                Text("Foon keeps allergies once a parent agrees. Ask a parent to add yours first.")
                            }
                        } else {
                            if let block = model.addBlock {
                                addBlockSection(block)
                            } else if model.showsStatement {
                                Section {
                                    Text(AllergyConsent.statement).font(.callout)
                                    HealthDataPolicyLink()
                                }
                            }
                            // Only when Save would keep what's chosen: while adding is blocked, a new tick can't be saved.
                            if model.addBlock == nil,
                               let summary = model.answer.flaggedSummary(for: ownProfile ? nil : member.firstName) {
                                Section {
                                    Chip(text: summary, systemImage: "exclamationmark.triangle.fill", tint: Palette.caution)
                                }
                            }
                            Section {
                                AllergenChips(selection: $model.answer.allergens)
                                TextField("Other (like kiwi)", text: $model.answer.otherText)
                            } footer: {
                                Text("Foon flags dishes with these. It's a helper, not a guarantee: still check labels.")
                            }
                        }
                        if let message = model.errorMessage {
                            Section { Text(message).foregroundStyle(.red) }
                        }
                    }
                }
                .foonRows()
            }
                .foonGrouped()
            .navigationTitle(ownProfile ? "Your allergies" : "\(member.firstName)'s allergies")
            .task { await model.load() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.needsConsent ? "Agree and save" : "Save") {
                        Task {
                            guard let saved = await model.save() else { return }
                            dismiss()
                            await library.showAllergies(saved, for: member, members: store.members)
                        }
                    }
                    .disabled(!model.canSave)
                }
            }
            .sheet(isPresented: $agreeingOwn) {
                OwnAllergiesAgreementView(memberID: member.id, summary: store.agreements.allergy?.ownSummary) {
                    await model.refreshAgreements()
                }
            }
        }
    }

    /// Adding waits on an agreement (#277); taking one away still saves.
    private func addBlockSection(_ block: AllergyAddBlock) -> some View {
        Section {
            switch block {
            case .waitingOnParent:
                Text("A parent needs to agree to Foon's new allergy wording before anyone adds allergies.")
            case .ownAgreementNeeded:
                Text("Foon asks you to agree before it keeps new allergies on your profile.")
                Button("Review") { agreeingOwn = true }
                    .accessibilityHint("Shows what you agree to for your own allergies")
            case .updateFoon:
                Text("Update Foon to review the new wording.")
            }
        } footer: {
            Text("You can still take allergies away, and the ones here still flag dishes.")
        }
    }
}

@MainActor @ViewBuilder
private func noraAllergiesPreview() -> some View {
    let store = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    MemberAllergiesView(member: Member.sampleFamily[4], household: .preview(), library: .preview())
        .environment(store)
        .environment(library)
        .task { await store.load() }
}

#Preview("Nora, who can't have milk") { noraAllergiesPreview() }

#Preview("Nora · Dark") { noraAllergiesPreview().preferredColorScheme(.dark) }

#Preview("Nora · AX2") { noraAllergiesPreview().dynamicTypeSize(.accessibility2) }

#Preview("Grace, not a parent, changing her own") {
    let grace = Member.sampleFamily[2]
    let store = HouseholdStore.preview()
    var allergies = LibraryClient.preview()
    allergies.allergies = { _ in [AllergyRow(memberID: grace.id, allergen: .peanuts, customText: nil)] }
    let library = LibraryStore(householdID: Household.sample.id, client: allergies)
    return MemberAllergiesView(member: grace, ownProfile: true, household: .preview(), library: allergies)
        .environment(store)
        .environment(library)
        .task { await store.load() }
}

#Preview("Grace, before a parent agreed to keep allergies") {
    let store = HouseholdStore.preview()
    var household = HouseholdClient.preview()
    household.allergyAlerts = { _ in .neverOn }
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    return MemberAllergiesView(member: Member.sampleFamily[2], ownProfile: true, household: household,
                               library: .preview())
        .environment(store)
        .environment(library)
        .task { await store.load() }
}

#Preview("Grace, before she agrees for her own") {
    let grace = Member.sampleFamilySignedInAsGrace[2]
    let store = HouseholdStore.preview()
    var household = HouseholdClient.preview()
    household.agreements = { _ in .previewOwnNeeded }
    var allergies = LibraryClient.preview()
    allergies.allergies = { _ in [AllergyRow(memberID: grace.id, allergen: .peanuts, customText: nil)] }
    let library = LibraryStore(householdID: Household.sample.id, client: allergies)
    return MemberAllergiesView(member: grace, ownProfile: true, household: household, library: allergies)
        .environment(store)
        .environment(library)
        .task { await store.load() }
}

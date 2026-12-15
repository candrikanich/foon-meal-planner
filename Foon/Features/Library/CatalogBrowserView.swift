import SwiftUI

/// Browse ideas: Foon's starter dishes by category. Planners copy a dish into the library to make it
/// their own; everyone else can look.
struct CatalogBrowserView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    let canAdd: Bool

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let message = library.errorMessage {
                        Text(message).font(.foonBody).foregroundStyle(.red)
                    }
                    if !library.catalog.isEmpty {
                        Text("A starting point, not a rulebook.")
                            .font(.foonBody)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(library.catalogSections) { section in
                        Section(section.category) {
                            ForEach(section.dishes) { dish in
                                CatalogDishRow(dish: dish, canAdd: canAdd)
                            }
                        }
                    }
                }
                .foonRows()
            }
            .foonGrouped()
            .overlay {
                if library.catalog.isEmpty {
                    ContentUnavailableView("No ideas yet", systemImage: "sparkles",
                                           description: Text("Pull to refresh the library, then try again."))
                }
            }
            .navigationTitle("Browse ideas")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear { library.clearError() }
            .onDisappear { library.clearError() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// A starter dish with its first few ingredients, its allergy flags, and an Add button, or a check once it's in the library.
struct CatalogDishRow: View {
    @Environment(LibraryStore.self) private var library
    let dish: CatalogDish
    let canAdd: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(dish.name).font(.foonHeadline)
                if !dish.ingredients.isEmpty {
                    Text(dish.ingredients.prefix(4).joined(separator: ", "))
                        .font(.foonCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                AllergyChips(check: DraftAllergies.check(catalog: dish, members: library.allergies,
                                                         lookup: library.lookup))
            }
            Spacer(minLength: 0)
            trailing
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var trailing: some View {
        if library.isInLibrary(dish) {
            Label("In your library", systemImage: "checkmark.circle.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(Palette.herb)
        } else if canAdd {
            Button("Add") { Task { await library.add(dish) } }
                .buttonStyle(.pill(.tinted))
                .disabled(library.addingDishIDs.contains(dish.id))
                .accessibilityLabel("Add \(dish.name) to your library")
        }
    }
}

@MainActor @ViewBuilder
private func catalogPreview(canAdd: Bool = true) -> some View {
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    CatalogBrowserView(canAdd: canAdd)
        .environment(library)
        .task { await library.load(members: Member.sampleFamily) }
}

#Preview { catalogPreview() }

#Preview("Member") { catalogPreview(canAdd: false) }

#Preview("Dark") { catalogPreview().preferredColorScheme(.dark) }

#Preview("AX2") { catalogPreview().dynamicTypeSize(.accessibility2) }

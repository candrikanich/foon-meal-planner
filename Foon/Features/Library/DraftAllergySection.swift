import SwiftUI

/// The allergy flags at the top of a dish form (`DraftAllergies`), or nothing when there's nothing to say.
struct DraftAllergySection: View {
    let check: AllergyCheck

    var body: some View {
        if !check.texts.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    AllergyChips(check: check)
                }
            }
        }
    }
}

import SwiftUI

/// The lists and store mode work from the phone's copy with no signal, and that copy holds no allergies. Until they're read,
/// this stands where the family's allergy cautions would, so a list never reads as safe by saying nothing (#428). Notes already
/// on a line stay: they were written when the list was.
struct AllergiesUnreadNote: View {
    var body: some View {
        Label(AllergyMatcher.offlineNote, systemImage: "exclamationmark.triangle.fill")
            .font(.foonCaption)
            .foregroundStyle(Palette.caution)
            .accessibilityElement(children: .combine)
    }
}

#Preview("Allergies unread") {
    List { Section { AllergiesUnreadNote() } }
}

#Preview("Allergies unread · Dark") {
    List { Section { AllergiesUnreadNote() } }.preferredColorScheme(.dark)
}

#Preview("Allergies unread · AX3") {
    List { Section { AllergiesUnreadNote() } }.dynamicTypeSize(.accessibility3)
}

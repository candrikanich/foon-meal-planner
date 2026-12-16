import SwiftUI

/// The emoji grid from setup, shared with renaming (#412).
struct HouseholdEmojiGrid: View {
    let choices: [String]
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: Spacing.s) {
            ForEach(choices, id: \.self) { choice in
                Button {
                    selection = choice
                } label: {
                    Text(choice)
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(selection == choice ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Household emoji \(choice)")
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
            }
        }
    }
}

import SwiftUI

/// The top of the night sheet (#385): the dish and its sides, its allergy flags in plain view, and Start cooking.
/// The flags are the night card's own, so the sheet and the card always say the same thing.
struct NightDishCard: View {
    enum Dish: Equatable {
        case meal(name: String, sides: String?)
        case quickPick(String)
        case nothing
    }

    let dish: Dish
    let warnings: [String]
    /// Nil hides Start cooking: not tonight, no steps, or the dish is gone from the library.
    var startCooking: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            switch dish {
            case .meal(let name, let sides):
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(name).font(.foonTitle).foregroundStyle(Palette.ink)
                    if let sides {
                        Text(sides).font(.foonBody).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            case .quickPick(let label):
                Text(label).font(.foonTitle).foregroundStyle(Palette.ink)
            case .nothing:
                Text("Nothing planned yet").font(.foonBody).foregroundStyle(.secondary)
            }
            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    ForEach(warnings, id: \.self) { text in
                        Chip(text: text, systemImage: "exclamationmark.triangle.fill", tint: Palette.caution)
                    }
                }
            }
            if let startCooking {
                Button("Start cooking", systemImage: "frying.pan", action: startCooking)
                    .buttonStyle(.pill(.prominent, fullWidth: true))
                    .accessibilityHint("One step at a time, with timers")
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}

/// Who's home tonight, as faces. A planner taps someone to change it; everyone else just reads it.
struct WhoIsHomeGrid: View {
    struct Person: Identifiable {
        let member: Member
        let home: Bool
        var id: UUID { member.id }
    }

    let people: [Person]
    var onToggle: ((Member) -> Void)?
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 72

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: column), spacing: Spacing.s, alignment: .top)],
                  spacing: Spacing.m) {
            ForEach(people) { person in
                if let onToggle {
                    Button { onToggle(person.member) } label: { face(person) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isToggle)
                        .accessibilityHint("Changes whether they're home")
                } else {
                    face(person)
                }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private func face(_ person: Person) -> some View {
        VStack(spacing: Spacing.xs) {
            MemberAvatar(member: person.member, size: 44)
                .opacity(person.home ? 1 : 0.4)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                Text(person.member.firstName).foregroundStyle(Palette.ink)
                if person.home {
                    Image(systemName: "checkmark").foregroundStyle(Palette.herb)
                } else {
                    Text("Out").foregroundStyle(.secondary)
                }
            }
            .font(.foonCaption)
            .lineLimit(2)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.member.firstName)
        .accessibilityValue(person.home ? String(localized: "Home") : String(localized: "Out"))
    }
}

private struct NightDishCardPreview: View {
    let dish: NightDishCard.Dish
    var warnings: [String] = []
    var cooks = true

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        NightDishCard(dish: dish, warnings: warnings, startCooking: cooks ? {} : nil)
                        if case .meal = dish, cooks {
                            NavigationLink("Meal detail") { Text("Meal detail") }
                        }
                    } header: {
                        Text("Tuesday, Dec 16")
                    }
                    Section("Who's home") {
                        WhoIsHomeGrid(people: Member.sampleFamily.enumerated().map {
                            .init(member: $1, home: $0 != 2)
                        }, onToggle: { _ in })
                    }
                }
                .foonRows()
            }
            .foonGrouped()
            .navigationTitle("Tonight")
        }
    }
}

#Preview("Dish, flags, Start cooking") {
    NightDishCardPreview(dish: .meal(name: "Tacos", sides: "With rice and black beans"),
                         warnings: ["Contains milk (Nora)"])
}

#Preview("Can't check, gone from the library") {
    NightDishCardPreview(dish: .meal(name: "Grandma's stew", sides: nil),
                         warnings: ["No ingredients yet, so allergies can't be checked"], cooks: false)
}

#Preview("Quick pick") {
    NightDishCardPreview(dish: .quickPick("Takeout"), cooks: false)
}

#Preview("Nothing planned") {
    NightDishCardPreview(dish: .nothing, cooks: false)
}

#Preview("Dark") {
    NightDishCardPreview(dish: .meal(name: "Tacos", sides: "With rice and black beans"),
                         warnings: ["Contains milk (Nora)", "Contains tree nuts (Owen)"])
        .preferredColorScheme(.dark)
}

#Preview("Accessibility size") {
    NightDishCardPreview(dish: .meal(name: "Slow cooker chicken tortilla soup", sides: "With cornbread"),
                         warnings: ["Contains milk (Nora)"])
        .dynamicTypeSize(.accessibility2)
}

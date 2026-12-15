import SwiftUI

/// The weekly roundup a tap on "Rate this week's dinners" opens: the week's dishes this person was home for and hasn't rated,
/// each with the same four reactions as the card. About the food, never the cook.
struct RatingRoundupSheet: View {
    @Environment(DinnerStore.self) private var dinner
    @Environment(HouseholdStore.self) private var household
    @Environment(\.dismiss) private var dismiss
    let week: CalendarDay
    @State private var prompts: [DinnerPrompts.Prompt]?
    @State private var failed = false

    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let prompts {
                        if prompts.isEmpty {
                            Label("All rated. Thanks!", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.herb)
                        } else {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text("How were the dishes?").font(.foonHeadline).foregroundStyle(Palette.ink)
                                Text("About the food, never the cook.").font(.foonCaption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        ForEach(prompts) { prompt in
                            Section(dayTitle(prompt.night.date)) {
                                row(prompt)
                            }
                        }
                    } else if failed {
                        Text("Couldn't load this week's dinners. Check your connection and try again.")
                        Button("Try again") { Task { await load() } }
                    } else {
                        ProgressView()
                    }
                    if let message = dinner.errorMessage {
                        Text(message).font(.foonBody).foregroundStyle(.red)
                    }
                }
                .foonRows()
            }
            .foonGrouped()
            .navigationTitle("This week's dinners")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await load() }
        }
    }

    /// In the household's time zone, which the night's date is in, so it's the right weekday on a phone set elsewhere.
    private func dayTitle(_ day: CalendarDay) -> String {
        let calendar = settings.dayCalendar
        return day.date(in: calendar).formatted(
            Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).month().day())
    }

    private func row(_ prompt: DinnerPrompts.Prompt) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(prompt.dishName ?? String(localized: "Dinner")).font(.foonHeadline)
            // All four, named, so nobody has to guess what an icon means. Stacked when the names don't fit in a row.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { reactions(prompt) }
                VStack(alignment: .leading, spacing: Spacing.s) { reactions(prompt) }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    @ViewBuilder
    private func reactions(_ prompt: DinnerPrompts.Prompt) -> some View {
        ForEach(ReactionKind.allCases, id: \.self) { kind in
            Button {
                Task { await rate(prompt, kind) }
            } label: {
                Label(kind.title, systemImage: kind.systemImage).frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill(.tinted))
            .disabled(dinner.saving.contains(prompt.night.id))
        }
    }

    private func load() async {
        guard let me = household.me else { return }
        failed = false
        prompts = await dinner.unrated(me: me.id, settings: settings, week: week)
        failed = prompts == nil
    }

    private func rate(_ prompt: DinnerPrompts.Prompt, _ kind: ReactionKind) async {
        guard let me = household.me else { return }
        if await dinner.react(nightID: prompt.night.id, memberID: me.id, kind) {
            prompts?.removeAll { $0.id == prompt.id }
        }
    }
}

/// "Want these back?": a while after rating went weekly, once, on This Week. Yes brings back each night's prompt.
struct RatingsBackCard: View {
    @Environment(ReminderStore.self) private var reminders
    @Environment(HouseholdStore.self) private var household

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label("Want dinner ratings back each night?", systemImage: "fork.knife")
                .font(.foonHeadline)
            Text("Lately it's been a weekly roundup, since the nightly ones went unanswered.")
                .font(.foonCaption)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { buttons }
                VStack(alignment: .leading, spacing: Spacing.s) { buttons }
            }
        }
        .foonCard()
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Yes, each night") {
            guard let context = household.reminderContext else { return }
            Task { await reminders.takeRatingsBack(for: context) }
        }
        .buttonStyle(.pill(.prominent))
        Button("Keep it weekly") {
            if let me = household.me { reminders.keepRatingsWeekly(for: me.id) }
        }
        .buttonStyle(.pill(.tinted))
    }
}

#Preview("Want these back?") {
    RatingsBackCard()
        .padding()
        .environment(ReminderStore(householdID: Household.sample.id, client: .preview))
        .environment(HouseholdStore.preview())
}

#Preview("Roundup") {
    roundupPreview()
}

#Preview("Roundup, dark") {
    roundupPreview().preferredColorScheme(.dark)
}

#Preview("Roundup, largest text") {
    roundupPreview().dynamicTypeSize(.accessibility2)
}

@MainActor private func roundupPreview() -> some View {
    let store = HouseholdStore.preview()
    return RatingRoundupSheet(week: CalendarDay(year: 2026, month: 11, day: 1))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(store)
        .task { await store.load() }
}

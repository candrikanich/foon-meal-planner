import SwiftUI

/// Cook mode (docs/spec.md → Cook mode): one step per screen in big type, one-tap timers found in the step, the
/// screen kept awake, and allergy flags and tonight's serving notes up front. For beginner cooks as much as anyone.
struct CookModeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let meal: LibraryMeal
    /// What the dish contains that someone can't have (`CookAllergies`). Never behind a tap.
    let allergies: AllergyCheck
    /// "Nora: keep everything separate", for whoever is home tonight (or everyone's, when it isn't tonight's dish).
    let servingNotes: [String]
    /// Whether the notes are tonight's (who's home), which titles them "Tonight".
    let notesAreTonight: Bool
    @State private var timers: CookTimers
    @State private var page = 0
    #if os(macOS)
    /// Keeps the Mac's display from sleeping mid-step.
    @State private var awake: NSObjectProtocol?
    #endif

    init(meal: LibraryMeal, allergies: AllergyCheck, servingNotes: [String], notesAreTonight: Bool = false,
         timers: CookTimers = CookTimers()) {
        self.meal = meal
        self.allergies = allergies
        self.servingNotes = servingNotes
        self.notesAreTonight = notesAreTonight
        _timers = State(initialValue: timers)
    }

    /// Page 0 is "Before you start"; then one page per step.
    private var pageCount: Int { meal.steps.count + 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                #if os(iOS)
                // Swipe between steps as well as the buttons.
                TabView(selection: $page) {
                    beforeYouStart.tag(0)
                    ForEach(Array(meal.steps.enumerated()), id: \.offset) { index, step in
                        stepPage(step, number: index + 1).tag(index + 1)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                #else
                Group {
                    if page == 0 { beforeYouStart } else { stepPage(meal.steps[page - 1], number: page) }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                #endif
                if !timers.running.isEmpty { runningTimers }
                controls
            }
            .background(Palette.cream)
            .navigationTitle(meal.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { keepAwake(true) }
        .onDisappear {
            keepAwake(false)
            timers.stopAll()
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }

    // MARK: - Pages

    private var beforeYouStart: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Before you start").font(.foonLargeTitle).foregroundStyle(Palette.ink)
                if !allergies.texts.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text("Allergies").font(.foonHeadline).accessibilityAddTraits(.isHeader)
                        AllergyChips(check: allergies)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foonCard()
                }
                if !servingNotes.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(notesAreTonight ? String(localized: "Tonight") : String(localized: "Serving notes"))
                            .font(.foonHeadline)
                        ForEach(servingNotes, id: \.self) { note in
                            Label(note, systemImage: "fork.knife").font(.foonBody)
                        }
                    }
                    .foonCard()
                }
                if !meal.ingredients.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text("You'll need").font(.foonHeadline).accessibilityAddTraits(.isHeader)
                        ForEach(Array(meal.ingredients.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                                Text(line.name).font(.foonBody)
                                Spacer()
                                if let quantity = line.quantityText {
                                    Text(quantity).font(.foonBody).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .foonCard()
                }
                if meal.steps.isEmpty {
                    Text("This dish has no steps yet. Add them on the meal to cook along here.")
                        .font(.foonBody)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(Spacing.l)
        }
    }

    private func stepPage(_ step: String, number: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text("Step \(number) of \(meal.steps.count)").font(.foonHeadline).foregroundStyle(Palette.paprika)
                    StepProgress(step: number, of: meal.steps.count)
                }
                Text(step).font(.system(.title)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .foonCard(padding: Spacing.xl)
                ForEach(Array(CookSteps.timers(in: step).enumerated()), id: \.offset) { _, timer in
                    Button {
                        timers.start(timer, dish: meal.name)
                    } label: {
                        Label("Timer: \(timer.label)", systemImage: "timer")
                    }
                    // Tinted: Next is the page's one main action, and a step can hold more than one timer.
                    .buttonStyle(.pill(.tinted, fullWidth: true))
                    .accessibilityHint("Starts a timer; an alert goes off when it's done, even with the phone locked")
                }
            }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Timers and controls

    private var runningTimers: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: Spacing.s) {
                if timers.alertsOff {
                    Link(destination: Self.notificationSettings) {
                        Label("Alerts are off, so keep Foon open. Turn them on in Settings.", systemImage: "bell.slash")
                            .font(.foonCaption)
                    }
                    .tint(Palette.paprika)
                }
                ForEach(timers.running) { timer in
                    let remaining = timer.remaining(at: context.date)
                    HStack(spacing: Spacing.s) {
                        Image(systemName: remaining == 0 ? "bell.fill" : "timer")
                            .foregroundStyle(Palette.paprika)
                        Text(timer.label).font(.foonBody)
                        Spacer()
                        Text(remaining == 0 ? String(localized: "cook.timer.finished", defaultValue: "Done", comment: "Cook mode: a timer that has finished")
                                            : CookSteps.clock(remaining))
                            .font(.system(.title3).monospacedDigit())
                            .accessibilityLabel(remaining == 0 ? String(localized: "cook.timer.finished", defaultValue: "Done", comment: "Cook mode: a timer that has finished")
                                                               : String(localized: "\(CookSteps.spoken(remaining)) left"))
                        Button("Stop", systemImage: "xmark.circle.fill") { timers.stop(timer.id) }
                            .labelStyle(.iconOnly)
                            .font(.title2)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Stop the \(timer.label) timer")
                    }
                    .padding(.leading, Spacing.m)
                    .padding(.trailing, Spacing.xs)
                    .padding(.vertical, Spacing.xs)
                    .background(Palette.cardSurface, in: .rect(cornerRadius: Radius.card, style: .continuous))
                    .accessibilityElement(children: .contain)
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.s)
        }
    }

    // Side by side, "Start cooking" runs out of room at accessibility sizes, so the buttons stack there.
    private var controls: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Spacing.s))
                                                         : AnyLayout(HStackLayout(spacing: Spacing.s))
        return layout {
            Button {
                withAnimation { page = max(page - 1, 0) }
            } label: {
                Label("Back", systemImage: "chevron.left")
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .buttonStyle(.pill(.tinted, fullWidth: true))
            .disabled(page == 0)
            if page < pageCount - 1 {
                Button {
                    withAnimation { page += 1 }
                } label: {
                    Label(page == 0 ? "Start cooking" : "Next", systemImage: "chevron.right")
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .buttonStyle(.pill(.prominent, fullWidth: true))
            } else {
                Button { dismiss() } label: {
                    Label("All done", systemImage: "checkmark")
                }
                .buttonStyle(.pill(.prominent, fullWidth: true))
            }
        }
        .padding(Spacing.l)
    }

    /// The steps stay on screen with flour on your hands.
    private func keepAwake(_ on: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = on
        #elseif os(macOS)
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                          reason: "Cook mode")
        } else if !on, let activity = awake {
            ProcessInfo.processInfo.endActivity(activity)
            awake = nil
        }
        #endif
    }

    private static let notificationSettings: URL = {
        #if canImport(UIKit)
        URL(string: UIApplication.openNotificationSettingsURLString)!
        #else
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        #endif
    }()
}

/// How far through the steps: one segment per step, paprika up to this one. VoiceOver hears "Step 2 of 6" above it.
private struct StepProgress: View {
    let step: Int
    let of: Int

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(1...max(of, 1), id: \.self) { index in
                Capsule()
                    .fill(index <= step ? AnyShapeStyle(Palette.paprika) : AnyShapeStyle(Palette.paprika.opacity(0.14)))
                    .frame(height: 4)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview("Cook mode") {
    var meal = LibraryMeal.sampleLibrary[0]
    meal.steps = ["Brown the beef in a big pot.", "Add the beans and tomatoes. Simmer 30 minutes.",
                  "Rest 5-10 minutes, then serve."]
    return CookModeView(meal: meal, allergies: AllergyCheck(flags: [AllergyFlag(trigger: .allergen(.milk),
                            members: [AllergyFlag.Member(id: UUID(), firstName: "Nora")], ingredients: ["cheddar"])]),
                        servingNotes: ["Nora: keep everything separate before mixing"],
                        timers: CookTimers(notifier: .none))
}

#Preview("Cook mode, can't check allergies") {
    var meal = LibraryMeal.sampleLibrary[0]
    meal.steps = ["Brown the beef in a big pot."]
    let note = String(localized: "No ingredients yet, so allergies can't be checked")
    return CookModeView(meal: meal, allergies: AllergyCheck(note: note),
                        servingNotes: [], timers: CookTimers(notifier: .none))
}

#Preview("Cook mode, dark") {
    var meal = LibraryMeal.sampleLibrary[0]
    meal.steps = ["Brown the beef in a big pot.", "Add the beans and tomatoes. Simmer 30 minutes, then 10 more."]
    return CookModeView(meal: meal, allergies: AllergyCheck(), servingNotes: [], timers: CookTimers(notifier: .none))
        .preferredColorScheme(.dark)
}

#Preview("Cook mode, accessibility size") {
    var meal = LibraryMeal.sampleLibrary[0]
    meal.steps = ["Brown the beef in a big pot.", "Add the beans and tomatoes. Simmer 30 minutes."]
    return CookModeView(meal: meal, allergies: AllergyCheck(flags: [AllergyFlag(trigger: .allergen(.milk),
                            members: [AllergyFlag.Member(id: UUID(), firstName: "Nora")], ingredients: ["cheddar"])]),
                        servingNotes: ["Nora: keep everything separate before mixing"],
                        timers: CookTimers(notifier: .none))
        .dynamicTypeSize(.accessibility2)
}

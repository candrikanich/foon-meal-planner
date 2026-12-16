import SwiftUI

/// Says the week on screen is the phone's last read (#419), so nobody takes it for this minute's. The allergy flags on its cards
/// say they may be out of date; changes to the plan still need a connection and say so when tried.
struct OfflineWeekLine: View {
    let asOf: Date?

    private var text: String {
        guard let asOf else { return String(localized: "Offline, showing the last time Foon connected") }
        let time = asOf.formatted(date: Calendar.current.isDateInToday(asOf) ? .omitted : .abbreviated, time: .shortened)
        return String(localized: "Offline, as of \(time)")
    }

    var body: some View {
        Label(text, systemImage: "wifi.slash")
            .font(.foonCaption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityHint("Changes to the plan need a connection")
    }
}

#Preview("Offline, as of") {
    OfflineWeekLine(asOf: .now.addingTimeInterval(-3_600)).padding().background(Palette.cream)
}

#Preview("Offline, dark") {
    OfflineWeekLine(asOf: .now.addingTimeInterval(-3_600)).padding().background(Palette.cream)
        .preferredColorScheme(.dark)
}

#Preview("Offline, largest text") {
    OfflineWeekLine(asOf: nil).padding().background(Palette.cream)
        .dynamicTypeSize(.accessibility5)
}

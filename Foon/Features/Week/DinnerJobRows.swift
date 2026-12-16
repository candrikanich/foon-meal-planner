import SwiftUI

/// A night's dinner jobs and who has them (docs/spec.md → Dinner jobs). A planner can hand one to someone who's home that
/// night, or back to the rotation, from here (#409); everyone else just reads it.
struct DinnerJobRows: View {
    let rows: [DinnerJobs.Row]
    /// The people a planner can pick from: who's home that night.
    let candidates: [Member]
    let canPlan: Bool
    /// A job and who now has it, or nil for back to the rotation.
    let onPick: (DinnerJob, UUID?) -> Void

    var body: some View {
        ForEach(rows) { row in
            if canPlan {
                picker(row)
            } else {
                LabeledContent(row.job.title, value: row.member.firstName)
            }
        }
    }

    /// The person who has it stays on the list even if they've since been marked out, so the menu says what's true.
    private func choices(for row: DinnerJobs.Row) -> [Member] {
        candidates.contains { $0.id == row.member.id } ? candidates : [row.member] + candidates
    }

    private func picker(_ row: DinnerJobs.Row) -> some View {
        Menu {
            ForEach(choices(for: row)) { member in
                Button {
                    onPick(row.job, member.id)
                } label: {
                    if member.id == row.member.id {
                        Label(member.firstName, systemImage: "checkmark")
                    } else {
                        Text(member.firstName)
                    }
                }
            }
            if row.byHand {
                Divider()
                Button("Back to the rotation", systemImage: "arrow.uturn.backward") { onPick(row.job, nil) }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(row.job.title).foregroundStyle(.primary)
                    if row.byHand { Text("Picked by hand").font(.foonCaption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(row.member.firstName).foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(row.job.title), \(row.member.firstName)")
        .accessibilityHint("Choose who does it")
    }
}

#Preview("Planner") { previewRows(canPlan: true) }
#Preview("Dark") { previewRows(canPlan: true).preferredColorScheme(.dark) }
#Preview("Largest text") { previewRows(canPlan: true).dynamicTypeSize(.accessibility2) }
#Preview("Everyone else") { previewRows(canPlan: false) }

@MainActor private func previewRows(canPlan: Bool) -> some View {
    let family = Member.sampleFamily
    return Form {
        Section("Dinner jobs") {
            DinnerJobRows(
                rows: [.init(job: .setTable, member: family[0], byHand: false),
                       .init(job: .dishes, member: family[1], byHand: true)],
                candidates: family, canPlan: canPlan, onPick: { _, _ in })
        }
    }
}

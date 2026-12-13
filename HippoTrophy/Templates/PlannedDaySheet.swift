import SwiftUI

/// Picks the day for Plan Workout, before the editor opens on the copy.
struct PlanWorkoutSheet: View {
    let templateName: String
    let onChoose: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Makes a copy of \"\(templateName)\" for one day. The original stays as it is.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    PlannedDayPicker(day: $day)
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            .navigationTitle("Plan Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") { onChoose(day) }
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// The Day row of the template editor: Any Day for a template, or the day a
/// workout is planned for. A tap opens the sheet that changes one into the
/// other.
struct PlannedDayRow: View {
    @Binding var day: Date?
    @State private var showSheet = false

    var body: some View {
        Button {
            showSheet = true
        } label: {
            HStack {
                Text("Day")
                    .foregroundStyle(Color.primary)
                Spacer()
                Text(day.map { PlannedWorkouts.longLabel(for: $0) } ?? "Any Day")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $showSheet) {
            PlannedDaySheet(day: $day)
        }
    }
}

private struct PlannedDaySheet: View {
    @Binding var day: Date?
    @Environment(\.dismiss) private var dismiss
    @State private var isPlanned: Bool
    @State private var draft: Date

    init(day: Binding<Date?>) {
        _day = day
        _isPlanned = State(initialValue: day.wrappedValue != nil)
        _draft = State(initialValue: day.wrappedValue ?? Calendar.current.startOfDay(for: .now))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Day", selection: $isPlanned) {
                        Text("Any Day").tag(false)
                        Text("One Day").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text(isPlanned
                        ? "A planned workout: once you have trained it, it is gone."
                        : "A template: it stays, however often you train it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if isPlanned {
                        PlannedDayPicker(day: $draft)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            .navigationTitle("Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        day = isPlanned ? Calendar.current.startOfDay(for: draft) : nil
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// From today on: what is over can be logged, not planned. A day already over
/// when the sheet opens stays until another is picked.
private struct PlannedDayPicker: View {
    @Binding var day: Date

    var body: some View {
        DatePicker("Day", selection: $day, in: min(day, Calendar.current.startOfDay(for: .now))..., displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
    }
}

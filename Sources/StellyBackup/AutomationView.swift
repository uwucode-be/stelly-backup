import StellyCore
import SwiftUI

/// Editable form of a task's automation.
@MainActor
final class AutomationDraft: ObservableObject, Identifiable {
    enum Kind: Hashable { case none, everyHours, daily, weekly }

    let taskID: UUID?
    /// Only disks can start a backup when plugged in.
    @Published var isDisk: Bool
    @Published var name: String
    @Published var onConnect: Bool
    @Published var kind = Kind.none
    @Published var hours = 4
    @Published var time = Calendar.current.date(from: DateComponents(hour: 12, minute: 0))!
    @Published var weekday = 2
    @Published var staleDays: Int

    init(_ task: BackupTask? = nil) {
        taskID = task?.id
        isDisk = task.map { $0.destination.diskUUID != nil } ?? true
        name = task?.name ?? ""
        onConnect = task.map { $0.runOnConnect == true } ?? true
        staleDays = task?.staleAfterDays ?? 7
        func clock(_ hour: Int, _ minute: Int) -> Date {
            Calendar.current.date(from: DateComponents(hour: hour, minute: minute)) ?? Date()
        }
        switch task?.schedule {
        case nil: break
        case .everyHours(let value): (kind, hours) = (.everyHours, value)
        case .daily(let hour, let minute): (kind, time) = (.daily, clock(hour, minute))
        case .weekly(let day, let hour, let minute): (kind, weekday, time) = (.weekly, day, clock(hour, minute))
        }
    }

    var schedule: Schedule? {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        let (hour, minute) = (parts.hour ?? 12, parts.minute ?? 0)
        switch kind {
        case .none: return nil
        case .everyHours: return .everyHours(hours)
        case .daily: return .daily(hour: hour, minute: minute)
        case .weekly: return .weekly(weekday: weekday, hour: hour, minute: minute)
        }
    }

    func apply(to task: inout BackupTask) {
        task.runOnConnect = onConnect
        task.schedule = schedule
        task.staleAfterDays = staleDays
    }
}

struct AutomationFields: View {
    @ObservedObject var draft: AutomationDraft

    var body: some View {
        if draft.isDisk {
            Toggle("Sauvegarder dès que le disque est branché", isOn: $draft.onConnect)
        }
        Picker("Horaire", selection: $draft.kind) {
            Text("Aucun").tag(AutomationDraft.Kind.none)
            Text("Toutes les N heures").tag(AutomationDraft.Kind.everyHours)
            Text("Tous les jours").tag(AutomationDraft.Kind.daily)
            Text("Toutes les semaines").tag(AutomationDraft.Kind.weekly)
        }
        if draft.kind == .everyHours {
            Stepper("Toutes les \(draft.hours) h", value: $draft.hours, in: 1...48)
        }
        if draft.kind == .weekly {
            Picker("Jour", selection: $draft.weekday) {
                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
            }
        }
        if draft.kind == .daily || draft.kind == .weekly {
            DatePicker("Heure", selection: $draft.time, displayedComponents: .hourAndMinute)
        }
        Stepper("M'alerter sans réussite depuis \(draft.staleDays) jours", value: $draft.staleDays, in: 1...90)
    }
}

/// Automation of an existing task.
struct AutomationView: View {
    @ObservedObject var draft: AutomationDraft
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        Form {
            TextField("Nom", text: $draft.name)
            AutomationFields(draft: draft)
            HStack {
                Spacer()
                Button("Annuler", action: cancel)
                Button("Enregistrer", action: save)
                    .buttonStyle(PillButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
        .themed()
    }
}

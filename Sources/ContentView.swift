import SwiftUI
import EventKit
import UIKit

struct CalendarEvent: Identifiable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let calendarTitle: String
    let isAllDay: Bool
}

struct EventSection: Identifiable {
    let id: Date
    let dayLabel: String
    let events: [CalendarEvent]
}

enum TimeWindow: String, CaseIterable, Identifiable {
    case today = "Today"
    case next7Days = "7 Days"
    case next30Days = "30 Days"

    var id: String { rawValue }

    var dayCount: Int {
        switch self {
        case .today: return 1
        case .next7Days: return 7
        case .next30Days: return 30
        }
    }
}

enum PermissionState {
    case unknown
    case granted
    case denied
}

@MainActor
final class EventKitViewModel: ObservableObject {
    @Published var permissionState: PermissionState = .unknown
    @Published var statusText = "Checking calendar permission..."
    @Published var allEvents: [CalendarEvent] = []
    @Published var selectedWindow: TimeWindow = .next7Days
    @Published var searchText = ""
    @Published var lastError: String?

    private let store = EKEventStore()

    var filteredEvents: [CalendarEvent] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return allEvents
        }

        let query = searchText.lowercased()
        return allEvents.filter {
            $0.title.lowercased().contains(query) ||
            $0.calendarTitle.lowercased().contains(query)
        }
    }

    var sections: [EventSection] {
        let grouped = Dictionary(grouping: filteredEvents) { event in
            Calendar.current.startOfDay(for: event.startDate)
        }

        let dayFormatter = DateFormatter()
        dayFormatter.dateStyle = .full
        dayFormatter.timeStyle = .none

        return grouped.keys.sorted().map { day in
            let events = (grouped[day] ?? []).sorted { $0.startDate < $1.startDate }
            return EventSection(id: day, dayLabel: dayFormatter.string(from: day), events: events)
        }
    }

    var nextEvent: CalendarEvent? {
        let now = Date()
        return allEvents.first(where: { $0.endDate >= now })
    }

    func onAppear() {
        checkAuthorizationAndLoad()
    }

    func onWindowChanged() {
        if permissionState == .granted {
            loadEvents()
        }
    }

    func checkAuthorizationAndLoad() {
        let status = EKEventStore.authorizationStatus(for: .event)

        switch status {
        case .fullAccess, .authorized:
            permissionState = .granted
            statusText = "Loading your calendar events..."
            loadEvents()
        case .restricted, .denied:
            permissionState = .denied
            statusText = "Calendar access is denied. Enable it in Settings to use your planner."
            allEvents = []
        case .notDetermined, .writeOnly:
            permissionState = .unknown
            statusText = "Allow calendar access to see and manage your schedule."
            allEvents = []
        @unknown default:
            permissionState = .unknown
            statusText = "Unable to determine calendar permission status."
            allEvents = []
        }
    }

    func requestAccessAndLoad() {
        statusText = "Requesting calendar access..."

        store.requestFullAccessToEvents { [weak self] granted, error in
            Task { @MainActor in
                guard let self else { return }

                if let error {
                    self.lastError = error.localizedDescription
                    self.permissionState = .denied
                    self.statusText = "Access error: \(error.localizedDescription)"
                    self.allEvents = []
                    return
                }

                if granted {
                    self.permissionState = .granted
                    self.statusText = "Access granted. Loading events..."
                    self.loadEvents()
                } else {
                    self.permissionState = .denied
                    self.statusText = "Access denied. Enable Calendar access in Settings."
                    self.allEvents = []
                }
            }
        }
    }

    func loadEvents() {
        let start = Date()
        guard let end = Calendar.current.date(byAdding: .day, value: selectedWindow.dayCount, to: start) else {
            statusText = "Date range error."
            allEvents = []
            return
        }

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let fetched = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(200)
            .map {
                CalendarEvent(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: $0.title,
                    startDate: $0.startDate,
                    endDate: $0.endDate,
                    calendarTitle: $0.calendar.title,
                    isAllDay: $0.isAllDay
                )
            }

        allEvents = Array(fetched)
        statusText = allEvents.isEmpty
            ? "No events found for the selected range."
            : "\(allEvents.count) event(s) loaded."
    }

    func addQuickEvent(title: String, notes: String, start: Date, durationMinutes: Int) {
        guard permissionState == .granted else {
            lastError = "Calendar access is required before creating events."
            return
        }

        guard let calendar = store.defaultCalendarForNewEvents else {
            lastError = "No writable calendar available."
            return
        }

        let newEvent = EKEvent(eventStore: store)
        newEvent.title = title
        newEvent.notes = notes.isEmpty ? nil : notes
        newEvent.startDate = start
        newEvent.endDate = start.addingTimeInterval(TimeInterval(durationMinutes * 60))
        newEvent.calendar = calendar

        do {
            try store.save(newEvent, span: .thisEvent, commit: true)
            statusText = "Added \"\(title)\" to your calendar."
            loadEvents()
        } catch {
            lastError = error.localizedDescription
        }
    }
}

struct QuickAddEventSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (String, String, Date, Int) -> Void

    @State private var title = ""
    @State private var notes = ""
    @State private var start = Date().addingTimeInterval(900)
    @State private var durationMinutes = 30

    var body: some View {
        NavigationStack {
            Form {
                Section("Event") {
                    TextField("Title", text: $title)
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                }

                Section("Timing") {
                    DatePicker("Start", selection: $start)
                    Stepper(value: $durationMinutes, in: 15...240, step: 15) {
                        Text("Duration: \(durationMinutes) min")
                    }
                }
            }
            .navigationTitle("Quick Add")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(
                            title.trimmingCharacters(in: .whitespacesAndNewlines),
                            notes.trimmingCharacters(in: .whitespacesAndNewlines),
                            start,
                            durationMinutes
                        )
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct EventRowView: View {
    let event: CalendarEvent

    private var timeText: String {
        if event.isAllDay {
            return "All-day"
        }

        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none

        return "\(formatter.string(from: event.startDate)) - \(formatter.string(from: event.endDate))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(event.title)
                .font(.headline)
                .lineLimit(2)

            Text(timeText)
                .font(.subheadline)

            Text(event.calendarTitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct ContentView: View {
    @StateObject private var viewModel = EventKitViewModel()
    @State private var showQuickAdd = false
    @State private var showErrorAlert = false

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.permissionState == .denied {
                    deniedView
                } else if viewModel.permissionState == .unknown {
                    onboardingView
                } else {
                    agendaView
                }
            }
            .navigationTitle("My Agenda")
            .toolbar {
                if viewModel.permissionState == .granted {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Quick Add") {
                            showQuickAdd = true
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showQuickAdd) {
            QuickAddEventSheet { title, notes, start, durationMinutes in
                viewModel.addQuickEvent(title: title, notes: notes, start: start, durationMinutes: durationMinutes)
                if viewModel.lastError != nil {
                    showErrorAlert = true
                }
            }
        }
        .alert("Calendar Error", isPresented: $showErrorAlert) {
            Button("OK") {
                viewModel.lastError = nil
            }
        } message: {
            Text(viewModel.lastError ?? "Unknown error")
        }
        .onChange(of: viewModel.lastError) { _, newValue in
            showErrorAlert = newValue != nil
        }
        .onAppear {
            viewModel.onAppear()
        }
    }

    private var onboardingView: some View {
        VStack(spacing: 16) {
            Text("Plan your day with upcoming calendar events and quick add.")
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(viewModel.statusText)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Allow Calendar Access") {
                viewModel.requestAccessAndLoad()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private var deniedView: some View {
        VStack(spacing: 16) {
            Text("Calendar permission is off")
                .font(.headline)

            Text(viewModel.statusText)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Open Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            .buttonStyle(.borderedProminent)

            Button("Retry Permission Check") {
                viewModel.checkAuthorizationAndLoad()
            }
            .buttonStyle(.bordered)
        }
        .padding()
    }

    private var agendaView: some View {
        VStack(spacing: 12) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Next Up")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let next = viewModel.nextEvent {
                        Text(next.title)
                            .font(.headline)
                            .lineLimit(2)

                        Text(next.startDate, style: .relative)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No upcoming events")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal)

            Picker("Time Window", selection: $viewModel.selectedWindow) {
                ForEach(TimeWindow.allCases) { window in
                    Text(window.rawValue).tag(window)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .onChange(of: viewModel.selectedWindow) { _, _ in
                viewModel.onWindowChanged()
            }

            List {
                ForEach(viewModel.sections) { section in
                    Section(section.dayLabel) {
                        ForEach(section.events) { event in
                            EventRowView(event: event)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                viewModel.loadEvents()
            }
        }
        .searchable(text: $viewModel.searchText, prompt: "Search by title or calendar")
    }
}

#Preview {
    ContentView()
}

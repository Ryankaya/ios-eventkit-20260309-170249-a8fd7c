import SwiftUI
import EventKit

struct CalendarEvent: Identifiable {
    let id: String
    let title: String
    let dateText: String
    let calendarTitle: String
}

@MainActor
final class EventKitViewModel: ObservableObject {
    @Published var statusText = "Request calendar access to load your next 7 days of events."
    @Published var events: [CalendarEvent] = []

    private let store = EKEventStore()

    func requestAccessAndLoad() {
        statusText = "Requesting access..."

        store.requestFullAccessToEvents { [weak self] granted, error in
            Task { @MainActor in
                guard let self else { return }

                if let error {
                    self.statusText = "Access error: \(error.localizedDescription)"
                    self.events = []
                    return
                }

                if !granted {
                    self.statusText = "Access denied. Enable Calendar access in Settings."
                    self.events = []
                    return
                }

                self.loadEvents()
            }
        }
    }

    func loadEvents() {
        let start = Date()
        guard let end = Calendar.current.date(byAdding: .day, value: 7, to: start) else {
            statusText = "Date range error."
            events = []
            return
        }

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        let fetched = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(20)
            .map {
                CalendarEvent(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: $0.title,
                    dateText: formatter.string(from: $0.startDate),
                    calendarTitle: $0.calendar.title
                )
            }

        events = Array(fetched)
        statusText = events.isEmpty
            ? "No upcoming events found in the next 7 days."
            : "Showing \(events.count) upcoming event(s)."
    }
}

struct ContentView: View {
    @StateObject private var viewModel = EventKitViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text(viewModel.statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button("Request Access & Load Events") {
                    viewModel.requestAccessAndLoad()
                }
                .buttonStyle(.borderedProminent)

                Button("Refresh Events") {
                    viewModel.loadEvents()
                }
                .buttonStyle(.bordered)

                List(viewModel.events) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title)
                            .font(.headline)
                        Text(event.dateText)
                            .font(.subheadline)
                        Text(event.calendarTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            }
            .padding()
            .navigationTitle("EventKit Demo")
        }
    }
}

#Preview {
    ContentView()
}

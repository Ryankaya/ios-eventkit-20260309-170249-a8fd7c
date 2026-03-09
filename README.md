# ios-eventkit-20260309-170249-a8fd7c

Minimal SwiftUI iOS app demonstrating **EventKit** by requesting calendar permission and listing upcoming events from the next 7 days.

## What It Demonstrates
- Uses `EKEventStore.requestFullAccessToEvents(completion:)` to request calendar access.
- Queries events with `predicateForEvents(withStart:end:calendars:)` and renders results in SwiftUI.

## Apple Documentation Used
- https://developer.apple.com/documentation/eventkit
- https://developer.apple.com/documentation/eventkit/ekeventstore
- https://developer.apple.com/documentation/eventkit/ekeventstore/requestfullaccesstoevents(completion:)

## Run
1. Open the Xcode project.
2. Run on iOS 17+ simulator or device.
3. Tap **Request Access & Load Events**.

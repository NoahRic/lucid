import ActivityKit
import BackgroundTasks
import Foundation
import WidgetKit

/// Schedules & executes iOS `BGAppRefreshTask` wakes so active Charging / Climate Live Activities
/// refresh automatically in the background without requiring any cloud server.
public enum BackgroundRefreshManager {
    public static let taskIdentifier = "dev.noahric.lucidgravity.refresh"
    private static var registered = false

    public static func registerIfNeeded() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleAppRefresh(refreshTask)
        }
    }

    /// Schedule the next background refresh when signed in (more frequently if a Live Activity is active).
    public static func scheduleNextRefresh(liveActivityActive: Bool? = nil) {
        let store = SharedStore.shared
        guard !store.isDemoMode, store.loadSession() != nil else { return }

        let hasLiveActivity = liveActivityActive ?? !Activity<GravityActivityAttributes>.activities.isEmpty
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        // iOS decides the exact execution window; 5 min earliest when Live Activity is active, 20 min otherwise
        request.earliestBeginDate = Date(timeIntervalSinceNow: hasLiveActivity ? 5 * 60 : 20 * 60)

        do {
            try BGTaskScheduler.shared.submit(request)
            LucidDiagnosticsLog.shared.record(
                category: "bg",
                event: "schedule_refresh",
                details: ["liveActivity": String(hasLiveActivity)]
            )
        } catch {
            LucidDiagnosticsLog.shared.record(
                category: "bg",
                event: "schedule_refresh",
                status: "error",
                details: ["error": error.localizedDescription]
            )
        }
    }

    private static func handleAppRefresh(_ task: BGAppRefreshTask) {
        let start = Date()
        let work = Task {
            let store = SharedStore.shared
            let prefs = store.loadPreferences()
            guard !store.isDemoMode, let session = store.loadSession() else {
                task.setTaskCompleted(success: true)
                return
            }

            let client = DirectLucidGRPCClient()
            do {
                let resp = try await client.fetchVehicles(session: session, region: store.region)
                if let nextSession = resp.session {
                    store.saveSession(nextSession)
                }
                if !resp.vehicles.isEmpty {
                    let prevById = Dictionary(uniqueKeysWithValues: store.loadVehicles().map { ($0.vehicleId, $0) })
                    let merged = resp.vehicles.map { VehicleTelemetryRules.merge(previous: prevById[$0.vehicleId], next: $0) }
                    store.saveVehicles(merged)
                }

                await LucidIntentExecutor.syncWidgetsAndLiveActivities()

                let stillActive = !Activity<GravityActivityAttributes>.activities.isEmpty
                scheduleNextRefresh(liveActivityActive: stillActive)

                LucidDiagnosticsLog.shared.record(
                    category: "bg",
                    event: "bg_refresh_done",
                    durationMs: Int((Date().timeIntervalSince(start) * 1000.0).rounded()),
                    details: ["liveActivity": String(stillActive)]
                )
                task.setTaskCompleted(success: true)
            } catch {
                LucidDiagnosticsLog.shared.record(
                    category: "bg",
                    event: "bg_refresh_failed",
                    status: "error",
                    durationMs: Int((Date().timeIntervalSince(start) * 1000.0).rounded()),
                    details: ["error": error.localizedDescription]
                )
                scheduleNextRefresh()
                task.setTaskCompleted(success: false)
            }
        }

        task.expirationHandler = {
            work.cancel()
        }
    }
}

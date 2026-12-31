import ActivityKit
import AVFAudio
import Foundation
import Observation
import SwiftUI
import UIKit
import WidgetKit

public enum AppTab: String, CaseIterable, Identifiable {
    case overview
    case charging
    case climate
    case controls

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .overview: return "Overview"
        case .charging: return "Charging"
        case .climate: return "Climate"
        case .controls: return "Controls"
        }
    }

    public var symbol: String {
        switch self {
        case .overview: return "car.fill"
        case .charging: return "bolt.fill"
        case .climate: return "fan.fill"
        case .controls: return "slider.horizontal.3"
        }
    }
}

public struct ToastMessage: Identifiable, Equatable {
    public enum Kind { case info, success, error }
    public let id = UUID()
    public let text: String
    public let kind: Kind
}

@Observable
@MainActor
public final class AppViewModel {
    public var isSignedIn: Bool = false
    public var isDemoMode: Bool = false
    public var region: LucidRegion = .us
    public var userProfile: LucidUserProfile?
    public var vehicles: [LucidVehicle] = []
    public var selectedVehicleIndex: Int = 0
    public var extras: VehicleExtrasResponse?
    public var prefs: LucidPreferences = .default
    public var selectedTab: AppTab = .overview

    public var isLoggingIn: Bool = false
    public var loginError: String?
    public var isRefreshing: Bool = false
    public var busyCommands: Set<String> = []
    public var toast: ToastMessage?
    public var isLiveActivityRunning: Bool = false

    private let store: SharedStore
    private var lastOpenRefreshDate: Date = .distantPast
    private var lastOpenWakeDate: Date = .distantPast
    private var lastTargetTempEditDate: Date = .distantPast
    private var tempCommitTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?
    private var commandQueueTail: Task<Void, Never>?

    public init(store: SharedStore = .shared) {
        self.store = store
        self.prefs = store.loadPreferences()
        self.region = store.region
        self.userProfile = store.userProfile
        self.isDemoMode = store.isDemoMode
        self.vehicles = store.loadVehicles()
        self.selectedVehicleIndex = min(store.selectedVehicleIndex, max(0, vehicles.count - 1))
        self.isSignedIn = isDemoMode || (store.loadSession() != nil && !vehicles.isEmpty)
        self.isLiveActivityRunning = !Activity<GravityActivityAttributes>.activities.isEmpty
        if ProcessInfo.processInfo.arguments.contains("--demo") {
            enterDemoMode(scenario: .coldBattery)
        }
    }

    public var currentVehicle: LucidVehicle? {
        guard !vehicles.isEmpty else { return nil }
        let idx = min(selectedVehicleIndex, vehicles.count - 1)
        return vehicles[idx]
    }

    public var trustedClosures: TrustedClosures {
        guard let v = currentVehicle else {
            return TrustedClosures(
                chargePort: "CLOSED",
                frontCargo: "CLOSED",
                rearCargo: "CLOSED",
                chargePortReliable: true,
                cargoReliable: true
            )
        }
        return store.resolveTrustedClosures(for: v)
    }

    public var cutoutAssetName: String {
        VehicleTelemetryRules.resolveCutoutAssetName(
            for: currentVehicle,
            paintOverride: prefs.paintOverride,
            appearanceOverride: prefs.appearanceOverride
        )
    }

    public var effectiveTargetTempC: Double {
        guard let v = currentVehicle else { return prefs.targetTempC }
        if Date().timeIntervalSince(lastTargetTempEditDate) > 10 {
            return VehicleTelemetryRules.resolvedTargetTempC(for: v, preferredTargetC: prefs.targetTempC)
        }
        return prefs.targetTempC
    }

    public var climateDirection: ClimateDirection {
        guard let v = currentVehicle else { return .on }
        return VehicleTelemetryRules.climateDirection(
            for: v,
            targetTempC: effectiveTargetTempC,
            unit: prefs.unit
        )
    }

    public var preferredColorScheme: ColorScheme? {
        switch prefs.theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var client: LucidVehicleClientProtocol {
        DirectLucidGRPCClient()
    }

    // MARK: Auth & Demo

    public func login(email: String, password: String, region: LucidRegion) async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            loginError = "Email and password are required."
            return
        }
        isLoggingIn = true
        loginError = nil
        defer { isLoggingIn = false }

        do {
            let resp = try await client.login(email: trimmedEmail, password: password, region: region)
            self.region = region
            self.isDemoMode = false
            self.userProfile = resp.userProfile
            self.vehicles = resp.vehicles.map(VehicleTelemetryRules.sanitize)
            self.selectedVehicleIndex = 0
            self.isSignedIn = true

            store.region = region
            store.isDemoMode = false
            store.userProfile = resp.userProfile
            store.saveSession(resp.session)
            store.saveVehicles(self.vehicles)
            store.selectedVehicleIndex = 0
            if let v = currentVehicle {
                _ = store.resolveTrustedClosures(for: v)
            }

            reloadSystemSurfaces()
            await syncLiveActivity()
            scheduleAutoRefreshIfNeeded()
            showToast("Connected to Lucid Motors", kind: .success)
        } catch {
            loginError = error.localizedDescription
        }
    }

    public func enterDemoMode(scenario: DemoScenario = .normal) {
        isDemoMode = true
        isSignedIn = true
        let demoVehicle = LucidVehicle.demo(scenario)
        vehicles = [demoVehicle]
        selectedVehicleIndex = 0
        extras = LucidVehicle.demoExtras
        userProfile = LucidUserProfile(firstName: "Noah", lastName: "", email: "demo@noahric.dev", photoUrl: nil)

        store.isDemoMode = true
        store.saveVehicles(vehicles)
        store.selectedVehicleIndex = 0
        reloadSystemSurfaces()
        Task { await syncLiveActivity() }
        showToast("Previewing \(scenario.rawValue)", kind: .info)
    }

    public func switchDemoScenario(_ scenario: DemoScenario) {
        guard isDemoMode else { return }
        let demoVehicle = LucidVehicle.demo(scenario)
        vehicles = [demoVehicle]
        selectedVehicleIndex = 0
        store.saveVehicles(vehicles)
        reloadSystemSurfaces()
        Task { await syncLiveActivity() }
        showToast("Switched demo: \(scenario.rawValue)", kind: .info)
    }

    public func signOut() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        store.clearSessionAndVehicles()
        isSignedIn = false
        isDemoMode = false
        vehicles = []
        extras = nil
        userProfile = nil
        reloadSystemSurfaces()
        Task { await endAllLiveActivities() }
        showToast("Signed out", kind: .info)
    }

    // MARK: Preferences & Target Temperature

    public func updatePreferences(_ mutate: (inout LucidPreferences) -> Void) {
        mutate(&prefs)
        store.savePreferences(prefs)
        reloadSystemSurfaces()
        scheduleAutoRefreshIfNeeded()
    }

    public func selectVehicle(index: Int) {
        guard vehicles.indices.contains(index) else { return }
        selectedVehicleIndex = index
        store.selectedVehicleIndex = index
        reloadSystemSurfaces()
    }

    public func stepTargetTemperature(delta: Int) {
        lastTargetTempEditDate = Date()
        if prefs.unit == .miles {
            let currentF = Int(VehicleTelemetryRules.celsiusToFahrenheit(prefs.targetTempC).rounded())
            let nextF = max(59, min(86, currentF + delta))
            // Send exact unrounded Celsius: (F - 32) * 5 / 9
            prefs.targetTempC = VehicleTelemetryRules.fahrenheitToExactCelsius(Double(nextF))
        } else {
            let nextC = max(15.0, min(30.0, ((prefs.targetTempC + Double(delta) * 0.5) * 10).rounded() / 10))
            prefs.targetTempC = nextC
        }
        store.savePreferences(prefs)

        guard let v = currentVehicle, VehicleTelemetryRules.isClimateActive(v) else { return }
        tempCommitTask?.cancel()
        tempCommitTask = Task {
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let cur = currentVehicle, VehicleTelemetryRules.isClimateActive(cur) else { return }
            let isKeep = (cur.hvac.power ?? "").uppercased().contains("KEEP") || cur.hvac.power == "6"
            let label = VehicleTelemetryRules.formattedTargetTemp(celsius: prefs.targetTempC, unit: prefs.unit)
            await sendCommand(
                isKeep ? "climate_keep" : "climate_on",
                params: ["tempC": .double(prefs.targetTempC)],
                toastLabel: "Target temperature set to \(label)"
            )
        }
    }

    // MARK: Telemetry Refresh & App Resume

    public func handleSceneActive() async {
        // Re-sync from App Group in case a WidgetKit AppIntent or Control Center toggle changed state while backgrounded
        let storedVehicles = store.loadVehicles()
        if !storedVehicles.isEmpty {
            vehicles = storedVehicles
        }
        prefs = store.loadPreferences()
        isLiveActivityRunning = !Activity<GravityActivityAttributes>.activities.isEmpty
        await syncLiveActivity()

        guard isSignedIn, !isDemoMode else { return }
        guard Date().timeIntervalSince(lastOpenRefreshDate) >= 15 else { return }
        lastOpenRefreshDate = Date()

        await refreshVehicles(silent: true)
        await maybeWakeIfAsleepAfterRefresh()
    }

    public func refreshVehicles(silent: Bool = false) async {
        if isDemoMode {
            if let updated = store.updateCurrentVehicle({ v in
                var copy = v
                copy.system.lastUpdatedMs = Date().timeIntervalSince1970 * 1000.0
                return copy
            }) {
                vehicles[min(selectedVehicleIndex, vehicles.count - 1)] = updated
            }
            reloadSystemSurfaces()
            await syncLiveActivity()
            if !silent { showToast("Preview telemetry refreshed", kind: .info) }
            return
        }

        guard let session = store.loadSession() else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let resp = try await client.fetchVehicles(session: session, region: region)
            if let nextSession = resp.session {
                store.saveSession(nextSession)
            }
            let sawSentinel = resp.vehicles.contains { $0.bmsSentinel == true }
            if !resp.vehicles.isEmpty {
                let prevById = Dictionary(uniqueKeysWithValues: vehicles.map { ($0.vehicleId, $0) })
                vehicles = resp.vehicles.map { VehicleTelemetryRules.merge(previous: prevById[$0.vehicleId], next: $0) }
                store.saveVehicles(vehicles)
                if let current = currentVehicle {
                    _ = store.resolveTrustedClosures(for: current)
                    if VehicleTelemetryRules.isClimateActive(current),
                       let setC = current.hvac.setTemp?.c,
                       Date().timeIntervalSince(lastTargetTempEditDate) > 10 {
                        prefs.targetTempC = setC
                        store.savePreferences(prefs)
                    }
                }
            }

            reloadSystemSurfaces()
            await syncLiveActivity()
            scheduleAutoRefreshIfNeeded()

            if !silent {
                showToast(
                    sawSentinel ? "BMS waking up — kept last valid reading" : "Vehicle state updated",
                    kind: sawSentinel ? .info : .success
                )
            }
        } catch let err as LucidClientError {
            if case .unauthorized = err {
                showToast("Session expired — please sign in again", kind: .error)
                signOut()
            } else if !silent {
                showToast(err.localizedDescription, kind: .error)
            }
        } catch {
            if !silent {
                showToast(error.localizedDescription, kind: .error)
            }
        }
    }

    private func maybeWakeIfAsleepAfterRefresh() async {
        guard !isDemoMode, let v = currentVehicle else { return }
        let lastWake = [lastOpenWakeDate, store.lastWakeDate].compactMap { $0 }.max()
        guard VehicleTelemetryRules.shouldWakeOnOpen(
            for: v,
            wakeOnOpenPref: prefs.wakeOnOpen,
            lastWakeDate: lastWake
        ) else { return }
        lastOpenWakeDate = Date()

        guard let session = store.loadSession() else { return }
        store.lastWakeDate = Date()
        showToast("Waking Gravity for fresh telemetry…", kind: .info)
        if let res = try? await client.sendCommand(
            session: session,
            region: region,
            vehicleId: v.vehicleId,
            command: "wakeup",
            params: [:],
            autoWake: false
        ), let nextSession = res.session {
            store.saveSession(nextSession)
        }
        Task {
            try? await Task.sleep(for: .seconds(5))
            await refreshVehicles(silent: true)
        }
    }

    // MARK: Commands

    public func sendCommand(
        _ command: String,
        params: [String: AnySendableValue] = [:],
        toastLabel: String
    ) async {
        guard currentVehicle != nil else { return }
        busyCommands.insert(command)

        // Serialize commands so rapid multi-button taps while asleep share one wake
        // and never blast overlapping WakeupVehicle/RPC calls into a waking TCU.
        let previousTask = commandQueueTail
        let workTask = Task { @MainActor [weak self] in
            if let previousTask {
                await previousTask.value
            }
            guard let self else { return }
            await self.executeSerializedCommand(command, params: params, toastLabel: toastLabel)
        }
        commandQueueTail = workTask
        await workTask.value
        busyCommands.remove(command)
    }

    private func executeSerializedCommand(
        _ command: String,
        params: [String: AnySendableValue],
        toastLabel: String
    ) async {
        guard let v = currentVehicle else { return }

        if isDemoMode {
            let mutated = VehicleTelemetryRules.applyingOptimisticCommand(command, params: params, to: v)
            vehicles[min(selectedVehicleIndex, vehicles.count - 1)] = mutated
            store.saveVehicles(vehicles)
            reloadSystemSurfaces()
            await syncLiveActivity()
            showToast("\(toastLabel) (preview)", kind: .success)
            return
        }

        guard let session = store.loadSession() else {
            showToast("Not signed in", kind: .error)
            return
        }

        // Keep the wake + RPC + verify alive for up to ~30s if the phone locks right after tapping.
        var bgTaskID: UIBackgroundTaskIdentifier = .invalid
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "lucid-cmd-\(command)") {
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
                bgTaskID = .invalid
            }
        }
        defer {
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
                bgTaskID = .invalid
            }
        }

        // Skip WakeupVehicle when the car is already awake & telemetry is fresh
        let autoWake = VehicleTelemetryRules.shouldAutoWake(
            for: v,
            command: command,
            autoWakePref: prefs.autoWake
        )
        if command == "wakeup" || autoWake {
            store.lastWakeDate = Date()
        }
        if autoWake {
            showToast("Waking Gravity before sending \(command.replacingOccurrences(of: "_", with: " "))…", kind: .info)
        }

        do {
            let resp = try await client.sendCommand(
                session: session,
                region: region,
                vehicleId: v.vehicleId,
                command: command,
                params: params,
                autoWake: autoWake
            )
            if let nextSession = resp.session {
                store.saveSession(nextSession)
            }
            // Apply optimistic mutation to the LATEST vehicle snapshot so queued commands don't clobber each other,
            // and mark the vehicle awake + fresh so the next queued command immediately reuses the wake.
            let latest = currentVehicle ?? v
            var mutated = VehicleTelemetryRules.applyingOptimisticCommand(command, params: params, to: latest)
            if autoWake || command == "wakeup" {
                if VehicleTelemetryRules.isDeepSleepPowerState(mutated.system.powerState) {
                    mutated.system.powerState = "POWER_STATE_MONITOR"
                }
                mutated.system.lastUpdatedMs = Date().timeIntervalSince1970 * 1000.0
            }
            vehicles[min(selectedVehicleIndex, vehicles.count - 1)] = mutated
            store.saveVehicles(vehicles)
            if command == "keyless_driving_on" {
                let deadline = Date().addingTimeInterval(120)
                store.keylessDriveDeadline = deadline
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(122))
                    guard let self else { return }
                    self.store.keylessDriveDeadline = nil
                    self.reloadSystemSurfaces()
                    await self.syncLiveActivity()
                }
            } else if command == "keyless_driving_off" {
                store.keylessDriveDeadline = nil
            }
            store.lastActionDate = Date()
            reloadSystemSurfaces()
            await syncLiveActivity()
            scheduleAutoRefreshIfNeeded()
            showToast(toastLabel, kind: .success)

            // Follow-up settle polls to confirm vehicle state
            Task {
                try? await Task.sleep(for: .seconds(4))
                await refreshVehicles(silent: true)
                try? await Task.sleep(for: .seconds(6))
                await refreshVehicles(silent: true)
            }
        } catch {
            showToast(error.localizedDescription, kind: .error)
        }
    }

    // Convenience toggles
    public func toggleLock() async {
        guard let v = currentVehicle else { return }
        let locked = VehicleTelemetryRules.isLocked(v)
        await sendCommand(locked ? "unlock" : "lock", toastLabel: locked ? "Doors unlocked" : "Doors locked")
    }

    public func toggleClimate() async {
        guard let v = currentVehicle else { return }
        let active = VehicleTelemetryRules.isClimateActive(v)
        if active {
            await sendCommand("climate_off", toastLabel: "Cabin climate turned off")
        } else {
            await sendCommand(
                "climate_on",
                params: ["tempC": .double(prefs.targetTempC)],
                toastLabel: "Cabin preconditioning started"
            )
        }
    }

    public var keylessDriveDeadline: Date? {
        store.keylessDriveDeadline
    }

    public func toggleKeylessDrive() async {
        guard let v = currentVehicle else { return }
        let active = store.keylessDriveDeadline != nil || VehicleTelemetryRules.isKeylessActive(v)
        if !active && VehicleTelemetryRules.isCharging(v) {
            showToast("Unplug charger before starting Keyless Drive", kind: .info)
            return
        }
        await sendCommand(
            active ? "keyless_driving_off" : "keyless_driving_on",
            toastLabel: active ? "Keyless Drive canceled" : "Ready to drive — shift into Drive within 2 min"
        )
    }

    public func toggleFrunk() async {
        let open = trustedClosures.isFrunkOpen
        await sendCommand(open ? "frunk_close" : "frunk_open", toastLabel: open ? "Closing frunk" : "Opening frunk")
    }

    public func toggleTrunk() async {
        let open = trustedClosures.isTrunkOpen
        await sendCommand(open ? "trunk_close" : "trunk_open", toastLabel: open ? "Closing trunk" : "Opening trunk")
    }

    public func toggleChargePort() async {
        let open = trustedClosures.isChargePortOpen
        await sendCommand(
            open ? "charge_port_close" : "charge_port_open",
            toastLabel: open ? "Closing charge port" : "Opening charge port"
        )
    }

    public func loadExtras() async {
        guard let v = currentVehicle else { return }
        if isDemoMode {
            extras = LucidVehicle.demoExtras
            showToast("Loaded sample schedule & OTA history", kind: .info)
            return
        }
        guard let session = store.loadSession() else { return }
        do {
            let resp = try await client.fetchExtras(session: session, region: region, vehicle: v)
            if let nextSession = resp.session {
                store.saveSession(nextSession)
            }
            extras = resp
            showToast("Synced schedule, OTA & charging records", kind: .success)
        } catch {
            showToast(error.localizedDescription, kind: .error)
        }
    }

    // MARK: Live Activity Lifecycle (ActivityKit)

    public func syncLiveActivity() async {
        // Suppress Live Activities whenever connected to CarPlay audio route
        if Self.isCarPlayConnected() {
            await endAllLiveActivities()
            return
        }
        guard let v = currentVehicle else {
            await endAllLiveActivities()
            return
        }
        await ChargeNotificationManager.evaluate(vehicle: v, prefs: prefs, store: store)

        guard let state = GravityActivityAttributes.ContentState.from(vehicle: v, prefs: prefs) else {
            let isChargeComplete = VehicleTelemetryRules.isChargeComplete(v) && !VehicleTelemetryRules.isDriving(v)
            for activity in Activity<GravityActivityAttributes>.activities {
                if isChargeComplete,
                   (activity.content.state.mode == .charging || activity.content.state.mode == .chargingAndPreconditioning) {
                    let finalState = GravityActivityAttributes.ContentState.chargeCompleteBanner(
                        vehicle: v,
                        prefs: prefs
                    )
                    await activity.end(
                        ActivityContent(state: finalState, staleDate: nil),
                        dismissalPolicy: .after(Date().addingTimeInterval(15 * 60))
                    )
                } else {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                await HomeApnsClient.unregisterLiveActivity(activityId: activity.id)
            }
            isLiveActivityRunning = false
            return
        }

        let existing = Activity<GravityActivityAttributes>.activities
        if !existing.isEmpty {
            let stale = state.keylessDriveDeadline ?? Date().addingTimeInterval(15 * 60)
            for act in existing {
                await act.update(
                    ActivityContent(state: state, staleDate: stale)
                )
                if let tokenData = act.pushToken {
                    let hex = tokenData.map { String(format: "%02x", $0) }.joined()
                    await HomeApnsClient.registerLiveActivityToken(
                        activityId: act.id,
                        pushTokenHex: hex,
                        vehicleId: v.vehicleId
                    )
                }
            }
            isLiveActivityRunning = true
            return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            isLiveActivityRunning = false
            return
        }

        let attrs = GravityActivityAttributes(
            vehicleId: v.vehicleId,
            vehicleName: v.config.nickname ?? "Gravity GT",
            cutoutAssetName: cutoutAssetName
        )
        let stale = state.keylessDriveDeadline ?? Date().addingTimeInterval(15 * 60)
        do {
            let activity: Activity<GravityActivityAttributes>
            // Prefer APNs push-enabled Live Activity so home-apns can push live Dynamic Island updates;
            // gracefully fall back to local-only pushType: nil when aps-environment isn't provisioned yet.
            if let pushAct = try? Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: stale),
                pushType: .token
            ) {
                activity = pushAct
                let vehicleId = v.vehicleId
                Task.detached(priority: .utility) {
                    for await tokenData in pushAct.pushTokenUpdates {
                        let hex = tokenData.map { String(format: "%02x", $0) }.joined()
                        await HomeApnsClient.registerLiveActivityToken(
                            activityId: pushAct.id,
                            pushTokenHex: hex,
                            vehicleId: vehicleId
                        )
                    }
                }
            } else {
                activity = try Activity.request(
                    attributes: attrs,
                    content: ActivityContent(state: state, staleDate: stale),
                    pushType: nil
                )
            }
            _ = activity
            isLiveActivityRunning = true
        } catch {
            isLiveActivityRunning = false
            print("[LiveActivity] Failed to start:", error.localizedDescription)
        }
    }

    public func endAllLiveActivities() async {
        for activity in Activity<GravityActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
            await HomeApnsClient.unregisterLiveActivity(activityId: activity.id)
        }
        isLiveActivityRunning = false
    }

    private static func isCarPlayConnected() -> Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.contains { $0.portType == .carAudio }
    }

    // MARK: Deep Link Handling

    public func handleDeepLink(_ url: URL) {
        guard url.scheme == "lucidgravity" else { return }
        if let host = url.host, let tab = AppTab(rawValue: host) {
            selectedTab = tab
        }
    }

    // MARK: Auto-Refresh & Helpers

    private func scheduleAutoRefreshIfNeeded() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        guard isSignedIn, !isDemoMode else { return }

        let climateOn = currentVehicle.map(VehicleTelemetryRules.isClimateActive) ?? false
        let chargingOn = currentVehicle.map(VehicleTelemetryRules.isCharging) ?? false
        guard climateOn || chargingOn || prefs.autoRefresh else { return }

        let intervalSeconds: UInt64 = (climateOn || chargingOn) ? 45 : 60
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                await self?.refreshVehicles(silent: true)
            }
        }
    }

    private func reloadSystemSurfaces() {
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }

    public func showToast(_ text: String, kind: ToastMessage.Kind = .info) {
        toastDismissTask?.cancel()
        withAnimation(.spring(duration: 0.3)) {
            toast = ToastMessage(text: text, kind: kind)
        }
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                toast = nil
            }
        }
    }
}

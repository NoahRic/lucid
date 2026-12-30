import Foundation
import Security
import UserNotifications

// MARK: - App Group Shared Persistence (App + WidgetKit + Control Center + Live Activities)

public final class SharedStore: @unchecked Sendable {
    public static let appGroupID = "group.dev.noahric.lucidgravity"
    public static let shared = SharedStore()

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private enum Keys {
        static let sessionFallback = "lucid_gravity_session_v1"
        static let region = "lucid_gravity_region_v1"
        static let userProfile = "lucid_gravity_profile_v1"
        static let vehicles = "lucid_gravity_vehicles_v1"
        static let selectedVehicleIndex = "lucid_gravity_selected_index_v1"
        static let preferences = "lucid_gravity_prefs_v1"
        static let trustedClosures = "lucid_gravity_trusted_closures_v1"
        static let lastUpdatedAt = "lucid_gravity_last_updated_at_v1"
        static let lastActionAt = "lucid_gravity_last_action_at_v1"
        static let lastWakeAt = "lucid_gravity_last_wake_at_v1"
        static let keylessDriveDeadline = "lucid_gravity_keyless_deadline_v1"
        static let pendingCommand = "lucid_gravity_pending_cmd_v1"
        static let pendingCommandAt = "lucid_gravity_pending_cmd_at_v1"
        static let isDemoMode = "lucid_gravity_demo_mode_v1"
        static let chargeAlertTracker = "lucid_gravity_charge_alert_tracker_v1"
        static let apnsDeviceToken = "lucid_gravity_apns_device_token_v1"
        static let apnsStatusText = "lucid_gravity_apns_status_v1"
    }

    private enum KeychainKeys {
        static let service = "dev.noahric.lucidgravity.session"
        static let account = "primary-session"
    }

    public init(suiteName: String? = SharedStore.appGroupID) {
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) {
            self.defaults = suite
        } else {
            self.defaults = .standard
        }
    }

    // MARK: Session (Keychain preferred, App Group fallback for unsigned Simulator runs)

    public func loadSession() -> LucidSession? {
        if let data = defaults.data(forKey: Keys.sessionFallback),
           let decoded = try? decoder.decode(LucidSession.self, from: data) {
            return decoded
        }
        if let data = readKeychain(service: KeychainKeys.service, account: KeychainKeys.account),
           let decoded = try? decoder.decode(LucidSession.self, from: data) {
            // Mirror existing Keychain session into the App Group container so WidgetKit & AppIntents share auth
            defaults.set(data, forKey: Keys.sessionFallback)
            return decoded
        }
        return nil
    }

    public func saveSession(_ session: LucidSession?) {
        guard let session else {
            deleteKeychain(service: KeychainKeys.service, account: KeychainKeys.account)
            defaults.removeObject(forKey: Keys.sessionFallback)
            return
        }
        guard let data = try? encoder.encode(session) else { return }
        _ = writeKeychain(data, service: KeychainKeys.service, account: KeychainKeys.account)
        // Mirror into App Group UserDefaults (private to app + extensions) so WidgetKit & AppIntents can run commands
        defaults.set(data, forKey: Keys.sessionFallback)
    }

    // MARK: Region & Profile

    public var region: LucidRegion {
        get {
            guard let raw = defaults.string(forKey: Keys.region),
                  let r = LucidRegion(rawValue: raw) else { return .us }
            return r
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.region) }
    }

    public var userProfile: LucidUserProfile? {
        get {
            guard let data = defaults.data(forKey: Keys.userProfile) else { return nil }
            return try? decoder.decode(LucidUserProfile.self, from: data)
        }
        set {
            if let newValue, let data = try? encoder.encode(newValue) {
                defaults.set(data, forKey: Keys.userProfile)
            } else {
                defaults.removeObject(forKey: Keys.userProfile)
            }
        }
    }

    public var isDemoMode: Bool {
        get { defaults.bool(forKey: Keys.isDemoMode) }
        set { defaults.set(newValue, forKey: Keys.isDemoMode) }
    }

    // MARK: Vehicles

    public func loadVehicles() -> [LucidVehicle] {
        guard let data = defaults.data(forKey: Keys.vehicles),
              let list = try? decoder.decode([LucidVehicle].self, from: data) else {
            return []
        }
        return list.map(VehicleTelemetryRules.sanitize)
    }

    public func saveVehicles(_ vehicles: [LucidVehicle]) {
        guard let data = try? encoder.encode(vehicles) else { return }
        defaults.set(data, forKey: Keys.vehicles)
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastUpdatedAt)
    }

    public var selectedVehicleIndex: Int {
        get { max(0, defaults.integer(forKey: Keys.selectedVehicleIndex)) }
        set { defaults.set(max(0, newValue), forKey: Keys.selectedVehicleIndex) }
    }

    public func currentVehicle() -> LucidVehicle? {
        let list = loadVehicles()
        guard !list.isEmpty else { return nil }
        let idx = min(selectedVehicleIndex, list.count - 1)
        return list[idx]
    }

    public func updateCurrentVehicle(_ transform: (LucidVehicle) -> LucidVehicle) -> LucidVehicle? {
        var list = loadVehicles()
        guard !list.isEmpty else { return nil }
        let idx = min(selectedVehicleIndex, list.count - 1)
        let updated = transform(list[idx])
        list[idx] = updated
        saveVehicles(list)
        return updated
    }

    public var lastUpdatedDate: Date? {
        let ts = defaults.double(forKey: Keys.lastUpdatedAt)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    public var lastActionDate: Date? {
        get {
            let ts = defaults.double(forKey: Keys.lastActionAt)
            return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: Keys.lastActionAt)
            } else {
                defaults.removeObject(forKey: Keys.lastActionAt)
            }
        }
    }

    public var lastWakeDate: Date? {
        get {
            let ts = defaults.double(forKey: Keys.lastWakeAt)
            return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: Keys.lastWakeAt)
            } else {
                defaults.removeObject(forKey: Keys.lastWakeAt)
            }
        }
    }

    /// 2-minute timed Keyless Drive authorization window (nil once expired).
    public var keylessDriveDeadline: Date? {
        get {
            let ts = defaults.double(forKey: Keys.keylessDriveDeadline)
            guard ts > 0 else { return nil }
            let date = Date(timeIntervalSince1970: ts)
            return date > Date() ? date : nil
        }
        set {
            if let newValue, newValue > Date() {
                defaults.set(newValue.timeIntervalSince1970, forKey: Keys.keylessDriveDeadline)
            } else {
                defaults.removeObject(forKey: Keys.keylessDriveDeadline)
            }
        }
    }

    /// Short-lived pending widget command (auto-expires after 25s so it never gets stuck).
    public var pendingCommand: String? {
        let ts = defaults.double(forKey: Keys.pendingCommandAt)
        guard ts > 0, Date().timeIntervalSince1970 - ts < 25 else { return nil }
        return defaults.string(forKey: Keys.pendingCommand)
    }

    public func setPendingCommand(_ command: String?) {
        if let command, !command.isEmpty {
            defaults.set(command, forKey: Keys.pendingCommand)
            defaults.set(Date().timeIntervalSince1970, forKey: Keys.pendingCommandAt)
        } else {
            defaults.removeObject(forKey: Keys.pendingCommand)
            defaults.removeObject(forKey: Keys.pendingCommandAt)
        }
    }

    // MARK: Preferences

    public func loadPreferences() -> LucidPreferences {
        guard let data = defaults.data(forKey: Keys.preferences),
              let prefs = try? decoder.decode(LucidPreferences.self, from: data) else {
            return .default
        }
        return prefs
    }

    public func savePreferences(_ prefs: LucidPreferences) {
        guard let data = try? encoder.encode(prefs) else { return }
        defaults.set(data, forKey: Keys.preferences)
    }

    // MARK: Trusted Closures (Phantom-Open Filter Cache)

    public func loadTrustedClosures(vehicleId: String) -> TrustedClosures? {
        guard let data = defaults.data(forKey: Keys.trustedClosures),
              let map = try? decoder.decode([String: TrustedClosures].self, from: data) else {
            return nil
        }
        return map[vehicleId]
    }

    public func saveTrustedClosures(_ closures: TrustedClosures, vehicleId: String) {
        var map: [String: TrustedClosures] = [:]
        if let data = defaults.data(forKey: Keys.trustedClosures),
           let existing = try? decoder.decode([String: TrustedClosures].self, from: data) {
            map = existing
        }
        map[vehicleId] = closures
        if let encoded = try? encoder.encode(map) {
            defaults.set(encoded, forKey: Keys.trustedClosures)
        }
    }

    public func resolveTrustedClosures(for vehicle: LucidVehicle) -> TrustedClosures {
        let prev = loadTrustedClosures(vehicleId: vehicle.vehicleId)
        let result = VehicleTelemetryRules.resolveTrustedClosures(
            for: vehicle,
            previousTrusted: prev,
            isDemo: isDemoMode,
            lastWakeDate: lastWakeDate
        )
        if let updated = result.updatedCache, !isDemoMode {
            saveTrustedClosures(updated, vehicleId: vehicle.vehicleId)
        }
        return result.resolved
    }

    public func clearSessionAndVehicles() {
        saveSession(nil)
        userProfile = nil
        isDemoMode = false
        defaults.removeObject(forKey: Keys.vehicles)
        defaults.removeObject(forKey: Keys.lastUpdatedAt)
        defaults.removeObject(forKey: Keys.lastActionAt)
        defaults.removeObject(forKey: Keys.selectedVehicleIndex)
        defaults.removeObject(forKey: Keys.chargeAlertTracker)
    }

    // MARK: Charge Notification Session Tracker

    public func loadChargeAlertTracker(vehicleId: String) -> ChargeAlertTracker {
        guard let data = defaults.data(forKey: Keys.chargeAlertTracker),
              let map = try? decoder.decode([String: ChargeAlertTracker].self, from: data),
              let tracker = map[vehicleId] else {
            return ChargeAlertTracker()
        }
        return tracker
    }

    public func saveChargeAlertTracker(_ tracker: ChargeAlertTracker, vehicleId: String) {
        var map: [String: ChargeAlertTracker] = [:]
        if let data = defaults.data(forKey: Keys.chargeAlertTracker),
           let existing = try? decoder.decode([String: ChargeAlertTracker].self, from: data) {
            map = existing
        }
        map[vehicleId] = tracker
        if let encoded = try? encoder.encode(map) {
            defaults.set(encoded, forKey: Keys.chargeAlertTracker)
        }
    }

    public var apnsDeviceToken: String? {
        get { defaults.string(forKey: Keys.apnsDeviceToken) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: Keys.apnsDeviceToken)
            } else {
                defaults.removeObject(forKey: Keys.apnsDeviceToken)
            }
        }
    }

    public var apnsStatusText: String? {
        get { defaults.string(forKey: Keys.apnsStatusText) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: Keys.apnsStatusText)
            } else {
                defaults.removeObject(forKey: Keys.apnsStatusText)
            }
        }
    }

    // MARK: Keychain Helpers

    private func writeKeychain(_ data: Data, service: String, account: String) -> Bool {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    private func readKeychain(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func deleteKeychain(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - On-Device Charging Alerts (Real Telemetry + Auto-Updated ETA Fallback)

public struct ChargeAlertTracker: Codable, Hashable, Sendable {
    public var wasCharging: Bool = false
    public var wasDCFastCharging: Bool = false
    public var lastLimitPercent: Int?
    public var sessionStartedAt: Date?
    public var lastNotifiedNearLimitSessionKey: String?
    public var lastNotifiedCompleteSessionKey: String?

    public init() {}
}

public enum ChargeNotificationManager {
    private static func nearLimitEtaID(for vehicleId: String) -> String { "lucid.charge.dc_near_limit.\(vehicleId)" }
    private static func nearLimitLiveID(for vehicleId: String) -> String { "lucid.charge.dc_near_limit_live.\(vehicleId)" }
    private static func completeEtaID(for vehicleId: String) -> String { "lucid.charge.complete_eta.\(vehicleId)" }
    private static func completeLiveID(for vehicleId: String) -> String { "lucid.charge.complete_live.\(vehicleId)" }

    public static func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    @discardableResult
    public static func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    public static func evaluate(
        vehicle: LucidVehicle,
        prefs: LucidPreferences,
        store: SharedStore = .shared,
        now: Date = Date()
    ) async {
        guard !store.isDemoMode else { return }

        let center = UNUserNotificationCenter.current()
        let auth = await center.notificationSettings().authorizationStatus
        let canNotify = (auth == .authorized || auth == .provisional || auth == .ephemeral)

        let vid = vehicle.vehicleId
        let name = vehicle.config.nickname?.isEmpty == false ? (vehicle.config.nickname ?? "Lucid Gravity") : "Lucid Gravity"
        var tracker = store.loadChargeAlertTracker(vehicleId: vid)

        let isCharging = VehicleTelemetryRules.isCharging(vehicle)
        let isComplete = VehicleTelemetryRules.isChargeComplete(vehicle)
        let isDC = VehicleTelemetryRules.isDCFastCharging(vehicle)
        let soc = VehicleTelemetryRules.flooredSoC(vehicle)
        let limit = vehicle.charging.limitPercent

        let limitKey = limit ?? tracker.lastLimitPercent ?? 100

        if isCharging {
            if !tracker.wasCharging {
                tracker.wasCharging = true
                tracker.wasDCFastCharging = isDC
                tracker.sessionStartedAt = now
                tracker.lastLimitPercent = limit
            } else {
                tracker.wasDCFastCharging = tracker.wasDCFastCharging || isDC
                if let limit { tracker.lastLimitPercent = limit }
            }

            let sessionTs = Int((tracker.sessionStartedAt ?? now).timeIntervalSince1970)
            let sessionKey = "\(vid)-\(sessionTs)-\(limitKey)"

            // 1) Fast Charging (DC): 5% shy of limit
            if canNotify, prefs.notifyFastChargeNearLimit, isDC, let limit, limit >= 50, let soc {
                let threshold = max(0, limit - 5)
                if soc >= threshold && soc < limit {
                    center.removePendingNotificationRequests(withIdentifiers: [nearLimitEtaID(for: vid)])
                    if tracker.lastNotifiedNearLimitSessionKey != sessionKey {
                        let remSuffix: String = {
                            guard let mins = vehicle.charging.minutesRemaining, mins > 0 else { return "" }
                            return " · ~\(VehicleTelemetryRules.formatMinutes(mins)) left"
                        }()
                        await deliverNow(
                            id: nearLimitLiveID(for: vid),
                            title: "Fast Charge Almost Done",
                            body: "\(name) is at \(soc)% (5% shy of your \(limit)% limit)\(remSuffix)"
                        )
                        tracker.lastNotifiedNearLimitSessionKey = sessionKey
                    }
                } else if soc < threshold,
                          let mins = vehicle.charging.minutesRemaining,
                          mins > 2,
                          tracker.lastNotifiedNearLimitSessionKey != sessionKey {
                    let totalPct = Double(max(1, limit - soc))
                    let toThresholdPct = Double(max(1, threshold - soc))
                    // DC charging tapers near the top, so reaching (limit - 5%) happens earlier than linear time
                    let estMinutes = max(1.0, (toThresholdPct / totalPct) * mins * 0.85)
                    await scheduleETA(
                        id: nearLimitEtaID(for: vid),
                        afterSeconds: estMinutes * 60.0,
                        title: "Fast Charge Almost Done",
                        body: "\(name) should be near \(threshold)% (5% shy of your \(limit)% limit)."
                    )
                } else {
                    center.removePendingNotificationRequests(withIdentifiers: [nearLimitEtaID(for: vid)])
                }
            } else {
                center.removePendingNotificationRequests(withIdentifiers: [nearLimitEtaID(for: vid)])
            }

            // 2) Charge Limit Complete (AC & DC) — scheduled ETA fallback updated on every refresh
            if canNotify,
               prefs.notifyChargeComplete,
               let mins = vehicle.charging.minutesRemaining,
               mins > 1,
               tracker.lastNotifiedCompleteSessionKey != sessionKey {
                let limitLabel = limit.map { "\($0)% " } ?? ""
                await scheduleETA(
                    id: completeEtaID(for: vid),
                    afterSeconds: mins * 60.0,
                    title: "Charging Complete",
                    body: "\(name) should now be at your \(limitLabel)charge limit."
                )
            } else if !prefs.notifyChargeComplete {
                center.removePendingNotificationRequests(withIdentifiers: [completeEtaID(for: vid)])
            }
        } else if isComplete {
            center.removePendingNotificationRequests(withIdentifiers: [
                nearLimitEtaID(for: vid),
                completeEtaID(for: vid),
            ])

            let sessionTs = Int((tracker.sessionStartedAt ?? now).timeIntervalSince1970)
            let sessionKey = "\(vid)-\(sessionTs)-\(limitKey)"

            if canNotify,
               prefs.notifyChargeComplete,
               tracker.wasCharging,
               tracker.lastNotifiedCompleteSessionKey != sessionKey {
                let rangeStr = VehicleTelemetryRules.formattedDistance(
                    km: VehicleTelemetryRules.primaryRangeKm(vehicle),
                    unit: prefs.unit
                )
                let body: String = {
                    if let limit, let soc {
                        return "\(name) reached your \(limit)% charge limit (\(soc)% · \(rangeStr) \(prefs.unit.rawValue))."
                    } else if let soc {
                        return "\(name) finished charging at \(soc)% (\(rangeStr) \(prefs.unit.rawValue))."
                    }
                    return "\(name) finished charging."
                }()
                await deliverNow(
                    id: completeLiveID(for: vid),
                    title: "Charging Complete",
                    body: body
                )
                tracker.lastNotifiedCompleteSessionKey = sessionKey
            }

            tracker.wasCharging = false
            tracker.wasDCFastCharging = false
        } else {
            // Unplugged, stopped early, fault, or idle — cancel pending ETA notifications
            center.removePendingNotificationRequests(withIdentifiers: [
                nearLimitEtaID(for: vid),
                completeEtaID(for: vid),
            ])
            tracker.wasCharging = false
            tracker.wasDCFastCharging = false
            tracker.sessionStartedAt = nil
        }

        store.saveChargeAlertTracker(tracker, vehicleId: vid)
    }

    private static func deliverNow(id: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let req = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(req)
        LucidDiagnosticsLog.shared.record(
            category: "notify",
            event: "deliver_now",
            details: ["id": id, "title": title]
        )
    }

    private static func scheduleETA(id: String, afterSeconds: TimeInterval, title: String, body: String) async {
        guard afterSeconds >= 30, afterSeconds <= 48 * 3600 else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: afterSeconds, repeats: false)
        let req = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(req)
    }
}

// MARK: - Shared home-apns Hub Client (Device Token + ActivityKit Live Activity Push Tokens)

public enum HomeApnsClient {
    public static let bundleId = "dev.noahric.lucidgravity"

    public static var apnsEnvironment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    private static func baseURL(from store: SharedStore = .shared) -> String? {
        let raw = store.loadPreferences().homeApnsURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    public static func registerDeviceToken(
        _ tokenHex: String,
        deviceName: String,
        store: SharedStore = .shared
    ) async {
        store.apnsDeviceToken = tokenHex
        guard let base = baseURL(from: store),
              let url = URL(string: "\(base)/v1/devices/register") else {
            store.apnsStatusText = "APNs hub URL not set"
            return
        }
        let body: [String: Any] = [
            "bundleId": bundleId,
            "token": tokenHex,
            "environment": apnsEnvironment,
            "deviceName": deviceName,
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                store.apnsStatusText = "Registered (\(apnsEnvironment))"
                LucidDiagnosticsLog.shared.record(
                    category: "apns",
                    event: "register_device",
                    details: ["env": apnsEnvironment, "suffix": String(tokenHex.suffix(6))]
                )
            } else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                store.apnsStatusText = "Hub HTTP \(code)"
            }
        } catch {
            store.apnsStatusText = "Hub unreachable (check Tailscale)"
        }
    }

    public static func registerLiveActivityToken(
        activityId: String,
        pushTokenHex: String,
        vehicleId: String,
        store: SharedStore = .shared
    ) async {
        guard let base = baseURL(from: store),
              let url = URL(string: "\(base)/v1/live-activities/register") else { return }
        let body: [String: Any] = [
            "bundleId": bundleId,
            "activityId": activityId,
            "pushToken": pushTokenHex,
            "environment": apnsEnvironment,
            "metadata": ["vehicleId": vehicleId],
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: req)
    }

    public static func unregisterLiveActivity(
        activityId: String,
        store: SharedStore = .shared
    ) async {
        guard let base = baseURL(from: store),
              let url = URL(string: "\(base)/v1/live-activities/register") else { return }
        let body: [String: Any] = [
            "bundleId": bundleId,
            "activityId": activityId,
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: req)
    }
}

import CryptoKit
import Foundation
import LucidProto

// MARK: - Protocol

public protocol LucidVehicleClientProtocol: Sendable {
    func login(email: String, password: String, region: LucidRegion) async throws -> LoginResponse
    func refreshToken(refreshToken: String, region: LucidRegion) async throws -> LucidSession
    func fetchVehicles(session: LucidSession, region: LucidRegion) async throws -> RefreshVehiclesResponse
    func sendCommand(
        session: LucidSession,
        region: LucidRegion,
        vehicleId: String,
        command: String,
        params: [String: AnySendableValue],
        autoWake: Bool
    ) async throws -> CommandResponse
    func fetchExtras(
        session: LucidSession,
        region: LucidRegion,
        vehicle: LucidVehicle
    ) async throws -> VehicleExtrasResponse
}

public enum LucidClientError: LocalizedError, Sendable {
    case invalidURL(String)
    case unauthorized(String)
    case rateLimited(retryAfterSeconds: Int?)
    case rpcError(code: String, message: String)
    case serverError(statusCode: Int, message: String)
    case decodingFailed(String)
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let s): return "Invalid Lucid endpoint: \(s)"
        case .unauthorized(let msg): return msg.isEmpty ? "Session expired. Please sign in again." : msg
        case .rateLimited(let sec):
            if let sec { return "Lucid API rate limited. Try again in \(sec)s." }
            return "Lucid API rate limited. Please wait a moment."
        case .rpcError(_, let msg): return msg
        case .serverError(_, let msg): return msg
        case .decodingFailed(let msg): return "Unexpected Lucid response: \(msg)"
        case .networkFailure(let msg): return msg
        }
    }
}

// MARK: - Direct On-Device Lucid gRPC + REST Client (Zero Cloud Run Dependency)

public struct DirectLucidGRPCClient: LucidVehicleClientProtocol {
    private let urlSession: URLSession

    public init(urlSession: URLSession? = nil) {
        if let urlSession {
            self.urlSession = urlSession
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 25
            config.waitsForConnectivity = false
            self.urlSession = URLSession(configuration: config)
        }
    }

    public static func host(for region: LucidRegion) -> String {
        switch region {
        case .us: return "mobile.deneb.prod.infotainment.pdx.atieva.com"
        case .eu: return "mobile.do.prod.eu.lcid.io"
        case .sa: return "mobile.ksag.prod.do.lucidcars.io"
        case .me: return "mobile.ksap.prod.do.lucidcars.io"
        }
    }

    // MARK: Login (Direct to Lucid /v1/login with gRPC LoginSession.Login fallback)

    public func login(email: String, password: String, region: LucidRegion) async throws -> LoginResponse {
        let host = Self.host(for: region)
        let deviceId = Self.stableDeviceID(for: email)

        // Lucid's direct /v1/login REST endpoint returns full rangeProjection.estimatedRange
        if let restResult = try await attemptDirectRestLogin(
            host: host,
            email: email,
            password: password,
            deviceId: deviceId,
            region: region
        ) {
            return restResult
        }

        // Fallback: direct gRPC LoginSession.Login
        return try await withDirectGRPCClient(host: host) { client in
            let loginClient = Mobilegateway_Protos_LoginSession.Client(wrapping: client)
            var req = Mobilegateway_Protos_LoginRequest()
            req.username = email
            req.password = password
            req.os = .ios
            req.notificationChannelType = .notificationChannelFirebase
            req.notificationDeviceToken = deviceId
            req.locale = "en_US"
            req.deviceID = deviceId
            req.clientName = "lucid-gravity-ios/1.0.0"

            let resp = try await self.grpcCallWithBackoff {
                try await loginClient.login(req)
            }

            let idToken = resp.sessionInfo.idToken
            let refreshToken = resp.sessionInfo.refreshToken
            let jwtExp = Self.jwtExpirySec(idToken)
            let expiry = jwtExp > 0 ? jwtExp : (resp.sessionInfo.expiryTimeSec > 0 ? Double(resp.sessionInfo.expiryTimeSec) : Date().timeIntervalSince1970 + 300)

            let session = LucidSession(
                idToken: idToken,
                refreshToken: refreshToken,
                gigyaJwt: resp.sessionInfo.gigyaJwt,
                expiryTimeSec: expiry
            )
            let profile = LucidUserProfile(
                firstName: resp.userProfile.firstName,
                lastName: resp.userProfile.lastName,
                email: resp.userProfile.email.isEmpty ? email : resp.userProfile.email,
                photoUrl: resp.userProfile.photoURL.isEmpty ? nil : resp.userProfile.photoURL
            )
            let vehicles = resp.userVehicleData.map(LucidTelemetryNormalizer.normalizeProtoVehicle)
            return LoginResponse(region: region.rawValue, session: session, userProfile: profile, vehicles: vehicles)
        }
    }

    // MARK: Token Refresh (Direct gRPC LoginSession.GetNewJWTToken)

    public func refreshToken(refreshToken: String, region: LucidRegion) async throws -> LucidSession {
        guard !refreshToken.isEmpty else {
            throw LucidClientError.unauthorized("Missing refresh token. Please sign in again.")
        }
        let host = Self.host(for: region)
        return try await withDirectGRPCClient(host: host) { client in
            let loginClient = Mobilegateway_Protos_LoginSession.Client(wrapping: client)
            var req = Mobilegateway_Protos_GetNewJWTTokenRequest()
            req.refreshToken = refreshToken

            let reply = try await self.grpcCallWithBackoff {
                try await loginClient.getNewJWTToken(req)
            }
            let idToken = reply.sessionInfo.idToken
            let nextRefresh = reply.sessionInfo.hasRefreshToken && !reply.sessionInfo.refreshToken.isEmpty
                ? reply.sessionInfo.refreshToken
                : refreshToken
            let jwtExp = Self.jwtExpirySec(idToken)
            let expiry = jwtExp > 0 ? jwtExp : (reply.sessionInfo.expiryTimeSec > 0 ? Double(reply.sessionInfo.expiryTimeSec) : Date().timeIntervalSince1970 + 300)

            return LucidSession(
                idToken: idToken,
                refreshToken: nextRefresh,
                gigyaJwt: reply.sessionInfo.gigyaJwt,
                expiryTimeSec: expiry
            )
        }
    }

    // MARK: Fetch Vehicles (Direct Lucid /v1/user_vehicles for rangeProjection + gRPC fallback)

    public func fetchVehicles(session: LucidSession, region: LucidRegion) async throws -> RefreshVehiclesResponse {
        let start = Date()
        var (sess, refreshed) = try await ensureFreshSession(session: session, region: region)
        let host = Self.host(for: region)

        // 1) Direct Lucid REST /v1/user_vehicles (fast & preserves Gravity rangeProjection.estimatedRange)
        var restRes = await attemptDirectRestVehicles(host: host, idToken: sess.idToken)
        if restRes.statusCode == 401, !sess.refreshToken.isEmpty, !refreshed {
            sess = try await refreshToken(refreshToken: sess.refreshToken, region: region)
            refreshed = true
            restRes = await attemptDirectRestVehicles(host: host, idToken: sess.idToken)
        }
        if let vehicles = restRes.vehicles {
            Self.logVehicleRefresh(source: "lucid-rest", vehicles: vehicles, startedAt: start)
            return RefreshVehiclesResponse(session: sess, vehicles: vehicles, source: "lucid-rest")
        }

        // 2) Fallback: Direct gRPC LoginSession.GetUserVehicles
        let (vehicles, finalSess) = try await runWithGRPCAuth(session: sess, alreadyRefreshed: refreshed, region: region) { client, metadata in
            let loginClient = Mobilegateway_Protos_LoginSession.Client(wrapping: client)
            let reply = try await self.grpcCallWithBackoff {
                try await loginClient.getUserVehicles(
                    Mobilegateway_Protos_GetUserVehiclesRequest(),
                    metadata: metadata
                )
            }
            return reply.userVehicleData.map(LucidTelemetryNormalizer.normalizeProtoVehicle)
        }
        Self.logVehicleRefresh(source: "lucid-grpc", vehicles: vehicles, startedAt: start)
        return RefreshVehiclesResponse(session: finalSess, vehicles: vehicles, source: "lucid-grpc")
    }

    // MARK: Vehicle Commands (100% Direct Lucid gRPC with Wake-and-Confirm)

    public func sendCommand(
        session: LucidSession,
        region: LucidRegion,
        vehicleId: String,
        command: String,
        params: [String: AnySendableValue] = [:],
        autoWake: Bool
    ) async throws -> CommandResponse {
        guard !vehicleId.isEmpty else {
            throw LucidClientError.rpcError(code: "INVALID_ARGUMENT", message: "Missing vehicle ID")
        }

        let cmdStart = Date()
        var startDetails: [String: String] = ["autoWake": String(autoWake)]
        for (k, v) in params where !k.lowercased().contains("token") && !k.lowercased().contains("password") {
            switch v {
            case .string(let s): startDetails["p.\(k)"] = s
            case .int(let i): startDetails["p.\(k)"] = String(i)
            case .double(let d): startDetails["p.\(k)"] = String(format: "%.4f", d)
            case .bool(let b): startDetails["p.\(k)"] = String(b)
            }
        }
        LucidDiagnosticsLog.shared.record(
            category: "command",
            event: "start:\(command)",
            details: startDetails
        )

        do {
            let (_, nextSession) = try await runWithGRPCAuth(session: session, alreadyRefreshed: false, region: region) { client, metadata in
                let vehicleClient = Mobilegateway_Protos_VehicleStateService.Client(wrapping: client)
                let sentryClient = Mobilegateway_Protos_SentryService.Client(wrapping: client)
                let tripClient = Mobilegateway_Protos_TripService.Client(wrapping: client)

                var didWake = false

                // Wake-and-Confirm: check fast unthrottled GetVehicleState; if asleep, call WakeupVehicle
                // and poll GetVehicleState until Gravity actually wakes before dispatching the command.
                if autoWake && command != "wakeup" {
                    var shouldWake = true
                    var baselineUpdatedMs: UInt64 = 0
                    var initialPowerStr = "UNKNOWN"

                    do {
                        var stateReq = Mobilegateway_Protos_GetVehicleStateRequest()
                        stateReq.vehicleID = vehicleId
                        let vs = try await vehicleClient.getVehicleState(stateReq, metadata: metadata)
                        initialPowerStr = Self.protoPowerStateString(vs.state.power)
                        baselineUpdatedMs = vs.state.lastUpdatedMs
                        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000.0)
                        let isStale = baselineUpdatedMs == 0 || (nowMs > baselineUpdatedMs && (nowMs - baselineUpdatedMs) > 180_000)
                        shouldWake = Self.isSleepingOrUnknownPowerState(initialPowerStr) || isStale
                        LucidDiagnosticsLog.shared.record(
                            category: "wake",
                            event: "pre_check",
                            details: [
                                "command": command,
                                "power": initialPowerStr,
                                "shouldWake": String(shouldWake),
                                "lastUpdatedMs": String(baselineUpdatedMs),
                                "hvac": String(vs.state.hvac.power.rawValue),
                                "rawPort": String(vs.state.body.chargePort.rawValue),
                            ]
                        )
                    } catch {
                        shouldWake = true
                        LucidDiagnosticsLog.shared.record(
                            category: "wake",
                            event: "pre_check",
                            status: "error",
                            details: ["command": command, "error": error.localizedDescription]
                        )
                    }

                    if shouldWake {
                        didWake = true
                        SharedStore.shared.lastWakeDate = Date()
                        let wakeStart = Date()
                        var wakeReq = Mobilegateway_Protos_WakeupVehicleRequest()
                        wakeReq.vehicleID = vehicleId
                        do {
                            _ = try await vehicleClient.wakeupVehicle(wakeReq, metadata: metadata)
                            LucidDiagnosticsLog.shared.record(
                                category: "wake",
                                event: "WakeupVehicle",
                                durationMs: Self.elapsedMs(since: wakeStart),
                                details: ["command": command, "initialPower": initialPowerStr]
                            )
                        } catch {
                            LucidDiagnosticsLog.shared.record(
                                category: "wake",
                                event: "WakeupVehicle",
                                status: "error",
                                durationMs: Self.elapsedMs(since: wakeStart),
                                details: ["command": command, "error": error.localizedDescription]
                            )
                        }

                        // Poll GetVehicleState every 2s (up to 12 attempts / ~24s) until Gravity is awake.
                        // If still asleep with zero telemetry change at attempt 5 (~10s), send one retry WakeupVehicle
                        // to recover from dropped cellular SMS wake packets.
                        var confirmedAwake = false
                        for attempt in 1...12 {
                            try? await Task.sleep(for: .seconds(2))
                            var pollReq = Mobilegateway_Protos_GetVehicleStateRequest()
                            pollReq.vehicleID = vehicleId
                            if let pollRes = try? await vehicleClient.getVehicleState(pollReq, metadata: metadata) {
                                let nextPower = Self.protoPowerStateString(pollRes.state.power)
                                let nextUpdatedMs = pollRes.state.lastUpdatedMs
                                let awakeNow = !Self.isSleepingOrUnknownPowerState(nextPower)
                                let telemetryAdvanced = baselineUpdatedMs > 0 && nextUpdatedMs > baselineUpdatedMs
                                LucidDiagnosticsLog.shared.record(
                                    category: "wake",
                                    event: "poll_\(attempt)",
                                    status: (awakeNow || telemetryAdvanced) ? "ok" : "waiting",
                                    details: [
                                        "power": nextPower,
                                        "awake": String(awakeNow),
                                        "updatedDeltaMs": String(Int64(nextUpdatedMs) - Int64(baselineUpdatedMs)),
                                        "rawPort": String(pollRes.state.body.chargePort.rawValue),
                                        "hvac": String(pollRes.state.hvac.power.rawValue),
                                    ]
                                )
                                if awakeNow || telemetryAdvanced {
                                    confirmedAwake = true
                                    break
                                }
                            }
                            if attempt == 5 {
                                let retryWakeStart = Date()
                                SharedStore.shared.lastWakeDate = Date()
                                do {
                                    _ = try await vehicleClient.wakeupVehicle(wakeReq, metadata: metadata)
                                    LucidDiagnosticsLog.shared.record(
                                        category: "wake",
                                        event: "WakeupVehicle_retry",
                                        durationMs: Self.elapsedMs(since: retryWakeStart),
                                        details: ["command": command, "attempt": "2"]
                                    )
                                } catch {
                                    LucidDiagnosticsLog.shared.record(
                                        category: "wake",
                                        event: "WakeupVehicle_retry",
                                        status: "error",
                                        durationMs: Self.elapsedMs(since: retryWakeStart),
                                        details: ["command": command, "error": error.localizedDescription]
                                    )
                                }
                            }
                        }

                        if confirmedAwake {
                            // Brief ECU settle beat so HVAC / body CAN modules finish booting after TCU wakes
                            try? await Task.sleep(for: .seconds(1))
                        } else {
                            LucidDiagnosticsLog.shared.record(
                                category: "wake",
                                event: "poll_timeout",
                                status: "timeout",
                                details: ["command": command]
                            )
                            throw LucidClientError.rpcError(
                                code: "DEADLINE_EXCEEDED",
                                message: "Gravity didn't wake up — weak cell signal or asleep. Tap to retry."
                            )
                        }
                    }
                } else if command == "wakeup" {
                    SharedStore.shared.lastWakeDate = Date()
                }

                let rpcStart = Date()
                try await self.dispatchCommand(
                    command: command,
                    params: params,
                    vehicleId: vehicleId,
                    vehicleClient: vehicleClient,
                    sentryClient: sentryClient,
                    tripClient: tripClient,
                    metadata: metadata
                )
                LucidDiagnosticsLog.shared.record(
                    category: "rpc",
                    event: command,
                    durationMs: Self.elapsedMs(since: rpcStart),
                    details: ["didWake": String(didWake)]
                )

                // Verify climate commands actually latched on the HVAC ECU.
                // Note: If Gravity is momentarily in LIVE_CHARGE / awake, SetCabinTemperature(HVAC_PRECONDITION)
                // can briefly report HVAC_ON (1) and then drop to HVAC_OFF ~8-10s later when transitioning
                // back to SLEEP_CHARGE. Handle both immediate OFF and transient HVAC_ON -> OFF drops.
                if command == "climate_on" || command == "climate_keep" {
                    try? await Task.sleep(for: .seconds(3))
                    var verifyReq = Mobilegateway_Protos_GetVehicleStateRequest()
                    verifyReq.vehicleID = vehicleId
                    if let verifyRes = try? await vehicleClient.getVehicleState(verifyReq, metadata: metadata) {
                        var hvacPower = verifyRes.state.hvac.power
                        var pwrState = verifyRes.state.power
                        let isRemoteLatched = hvacPower == .hvacPrecondition
                            || hvacPower == .hvacKeepTemp
                            || hvacPower == .hvacResidualHeating
                        var needsRetry = !(isRemoteLatched || hvacPower == .hvacOn)

                        LucidDiagnosticsLog.shared.record(
                            category: "climate",
                            event: "verify_after_send",
                            status: isRemoteLatched ? "ok" : (needsRetry ? "retry" : "watch_transient"),
                            details: [
                                "command": command,
                                "power": Self.protoPowerStateString(pwrState),
                                "hvacPower": String(hvacPower.rawValue),
                                "setTempC": String(format: "%.2f", verifyRes.state.hvac.frontLeftSetTemperature),
                            ]
                        )

                        // If Gravity reported transient HVAC_ON (1) instead of HVAC_PRECONDITION (3),
                        // wait 8s for LIVE_CHARGE -> SLEEP_CHARGE to settle and re-check whether it dropped to OFF.
                        if !isRemoteLatched && hvacPower == .hvacOn {
                            try? await Task.sleep(for: .seconds(8))
                            if let settleRes = try? await vehicleClient.getVehicleState(verifyReq, metadata: metadata) {
                                hvacPower = settleRes.state.hvac.power
                                pwrState = settleRes.state.power
                                let settledActive = hvacPower == .hvacPrecondition
                                    || hvacPower == .hvacKeepTemp
                                    || hvacPower == .hvacResidualHeating
                                    || hvacPower == .hvacOn
                                needsRetry = !settledActive
                                LucidDiagnosticsLog.shared.record(
                                    category: "climate",
                                    event: "verify_after_settle",
                                    status: settledActive ? "ok" : "retry",
                                    details: [
                                        "command": command,
                                        "power": Self.protoPowerStateString(pwrState),
                                        "hvacPower": String(hvacPower.rawValue),
                                        "setTempC": String(format: "%.2f", settleRes.state.hvac.frontLeftSetTemperature),
                                    ]
                                )
                            }
                        }

                        if needsRetry {
                            let retryStart = Date()
                            try? await self.dispatchCommand(
                                command: command,
                                params: params,
                                vehicleId: vehicleId,
                                vehicleClient: vehicleClient,
                                sentryClient: sentryClient,
                                tripClient: tripClient,
                                metadata: metadata
                            )
                            LucidDiagnosticsLog.shared.record(
                                category: "climate",
                                event: "retry:\(command)",
                                status: "retry",
                                durationMs: Self.elapsedMs(since: retryStart)
                            )
                        }
                    }
                }
                return ()
            }

            LucidDiagnosticsLog.shared.record(
                category: "command",
                event: "done:\(command)",
                durationMs: Self.elapsedMs(since: cmdStart)
            )
            return CommandResponse(ok: true, session: nextSession)
        } catch {
            LucidDiagnosticsLog.shared.record(
                category: "command",
                event: "failed:\(command)",
                status: "error",
                durationMs: Self.elapsedMs(since: cmdStart),
                details: ["error": error.localizedDescription]
            )
            throw error
        }
    }

    // MARK: Fetch Extras (Direct gRPC: GetVehicleState, GetOtaVersionHistory, GetCdrs, GetDocumentInfo)

    public func fetchExtras(
        session: LucidSession,
        region: LucidRegion,
        vehicle: LucidVehicle
    ) async throws -> VehicleExtrasResponse {
        let isGravity = (vehicle.config.model ?? "").uppercased().contains("GRAVITY")
        let vin = vehicle.config.vin ?? ""
        let emaId = vehicle.config.emaId ?? ""
        let swVersion = vehicle.chassis.softwareVersion ?? ""

        let (result, nextSession) = try await runWithGRPCAuth(session: session, alreadyRefreshed: false, region: region) { client, metadata in
            let vehicleClient = Mobilegateway_Protos_VehicleStateService.Client(wrapping: client)
            let chargingClient = Mobilegateway_Protos_ChargingService.Client(wrapping: client)

            async let scheduleRes: ChargingScheduleInfo? = {
                guard !vehicle.vehicleId.isEmpty else { return nil }
                var req = Mobilegateway_Protos_GetVehicleStateRequest()
                req.vehicleID = vehicle.vehicleId
                guard let resp = try? await vehicleClient.getVehicleState(req, metadata: metadata),
                      resp.hasChargingSchedule else { return nil }
                let s = resp.chargingSchedule
                return ChargingScheduleInfo(
                    schedule_on: s.scheduleOn,
                    start_time: s.startTime,
                    end_time: s.endTime,
                    weekday_on: s.weekdayOn
                )
            }()

            async let otaRes: [OTAHistoryEntry] = {
                guard !vin.isEmpty else { return [] }
                var req = Mobilegateway_Protos_GetOtaVersionHistoryRequest()
                req.vin = vin
                req.offset = 0
                req.limit = 25
                guard let resp = try? await vehicleClient.getOtaVersionHistory(req, metadata: metadata) else { return [] }
                return resp.values.compactMap { v in
                    guard !v.version.isEmpty else { return nil }
                    return OTAHistoryEntry(version: v.version, updateTime: v.updateTime)
                }
            }()

            async let cdrsRes: [ChargingRecord] = {
                guard !emaId.isEmpty else { return [] }
                var req = Mobilegateway_Protos_GetCdrsRequest()
                req.emaID = emaId
                req.offset = 0
                req.limit = 25
                guard let resp = try? await chargingClient.getCdrs(req, metadata: metadata) else { return [] }
                return resp.cdr.map { c in
                    ChargingRecord(
                        recordId: c.id,
                        startTime: c.hasStartDatetime ? Double(c.startDatetime.seconds) : nil,
                        stopTime: c.hasStopDatetime ? Double(c.stopDatetime.seconds) : nil,
                        totalEnergyKwh: c.totalEnergy,
                        chargeTimeSec: c.chargeTime,
                        idleTimeSec: c.idleTime,
                        locationName: c.hasLocation ? (c.location.name.isEmpty ? c.location.address : c.location.name) : "",
                        locationCity: c.hasLocation ? c.location.city : ""
                    )
                }
            }()

            async let releaseNotesUrl: String? = {
                guard !vehicle.vehicleId.isEmpty, !vin.isEmpty, !swVersion.isEmpty else { return nil }
                var req = Mobilegateway_Protos_GetDocumentInfoRequest()
                req.vehicleID = vehicle.vehicleId
                req.vin = vin
                req.version = swVersion
                req.documentType = isGravity ? .gtyReleaseNotesPre : .releaseNotesPre
                guard let resp = try? await vehicleClient.getDocumentInfo(req, metadata: metadata), !resp.url.isEmpty else { return nil }
                return resp.url
            }()

            async let recallNoticeUrl: String? = {
                guard !vehicle.vehicleId.isEmpty, !vin.isEmpty, !swVersion.isEmpty else { return nil }
                var req = Mobilegateway_Protos_GetDocumentInfoRequest()
                req.vehicleID = vehicle.vehicleId
                req.vin = vin
                req.version = swVersion
                req.documentType = isGravity ? .gtyRecallNotice : .recallNotice
                guard let resp = try? await vehicleClient.getDocumentInfo(req, metadata: metadata), !resp.url.isEmpty else { return nil }
                return resp.url
            }()

            return (
                await scheduleRes,
                await otaRes,
                await cdrsRes,
                VehicleDocuments(releaseNotesUrl: await releaseNotesUrl, recallNoticeUrl: await recallNoticeUrl)
            )
        }

        return VehicleExtrasResponse(
            chargingSchedule: result.0,
            otaHistory: result.1,
            chargingRecords: result.2,
            documents: result.3,
            session: nextSession
        )
    }

    // MARK: Command Dispatcher

    private func dispatchCommand(
        command: String,
        params: [String: AnySendableValue],
        vehicleId: String,
        vehicleClient: Mobilegateway_Protos_VehicleStateService.Client<HTTP2ClientTransport.TransportServices>,
        sentryClient: Mobilegateway_Protos_SentryService.Client<HTTP2ClientTransport.TransportServices>,
        tripClient: Mobilegateway_Protos_TripService.Client<HTTP2ClientTransport.TransportServices>,
        metadata: Metadata
    ) async throws {
        switch command {
        case "wakeup":
            var req = Mobilegateway_Protos_WakeupVehicleRequest()
            req.vehicleID = vehicleId
            _ = try await vehicleClient.wakeupVehicle(req, metadata: metadata)

        case "lock":
            var req = Mobilegateway_Protos_DoorLocksControlRequest()
            req.vehicleID = vehicleId
            req.doorLocation = [1, 2, 3, 4]
            req.lockState = .locked
            _ = try await vehicleClient.doorLocksControl(req, metadata: metadata)

        case "unlock":
            var req = Mobilegateway_Protos_DoorLocksControlRequest()
            req.vehicleID = vehicleId
            req.doorLocation = [1, 2, 3, 4]
            req.lockState = .unlocked
            _ = try await vehicleClient.doorLocksControl(req, metadata: metadata)

        case "frunk_open", "frunk_close":
            var req = Mobilegateway_Protos_FrontCargoControlRequest()
            req.vehicleID = vehicleId
            req.closureState = command == "frunk_open" ? .open : .closed
            _ = try await vehicleClient.frontCargoControl(req, metadata: metadata)

        case "trunk_open", "trunk_close":
            var req = Mobilegateway_Protos_RearCargoControlRequest()
            req.vehicleID = vehicleId
            req.closureState = command == "trunk_open" ? .open : .closed
            _ = try await vehicleClient.rearCargoControl(req, metadata: metadata)

        case "charge_port_open", "charge_port_close":
            var req = Mobilegateway_Protos_ControlChargePortRequest()
            req.vehicleID = vehicleId
            req.closureState = command == "charge_port_open" ? .open : .closed
            _ = try await vehicleClient.controlChargePort(req, metadata: metadata)

        case "windows_vent", "windows_open", "windows_close":
            var req = Mobilegateway_Protos_AllWindowControlRequest()
            req.vehicleID = vehicleId
            if command == "windows_vent" { req.state = .ventAll }
            else if command == "windows_open" { req.state = .autoDownAll }
            else { req.state = .autoUpAll }
            _ = try await vehicleClient.allWindowControl(req, metadata: metadata)

        case "lights_flash", "lights_on", "lights_off":
            var req = Mobilegateway_Protos_LightsControlRequest()
            req.vehicleID = vehicleId
            if command == "lights_flash" { req.action = .flash }
            else if command == "lights_on" { req.action = .on }
            else { req.action = .off }
            _ = try await vehicleClient.lightsControl(req, metadata: metadata)

        case "honk":
            var req = Mobilegateway_Protos_HonkHornRequest()
            req.vehicleID = vehicleId
            _ = try await vehicleClient.honkHorn(req, metadata: metadata)

        case "climate_on", "climate_keep":
            let rawTemp: Double = {
                if case let .double(d) = params["tempC"] { return d }
                return VehicleTelemetryRules.defaultClimateTempC
            }()
            let clampedTemp = min(30.0, max(15.0, rawTemp))
            var req = Mobilegateway_Protos_SetCabinTemperatureRequest()
            req.vehicleID = vehicleId
            req.temperature = clampedTemp // Exact unrounded Celsius
            req.state = command == "climate_keep" ? .hvacKeepTemp : .hvacPrecondition
            LucidDiagnosticsLog.shared.record(
                category: "climate",
                event: "SetCabinTemperature",
                details: [
                    "command": command,
                    "sentTempC": String(format: "%.4f", clampedTemp),
                    "sentTempF": String(format: "%.2f", VehicleTelemetryRules.celsiusToFahrenheit(clampedTemp)),
                    "sentState": String(req.state.rawValue),
                ]
            )
            _ = try await vehicleClient.setCabinTemperature(req, metadata: metadata)

        case "climate_off":
            var req = Mobilegateway_Protos_SetCabinTemperatureRequest()
            req.vehicleID = vehicleId
            req.temperature = 0.0
            req.state = .hvacOff
            _ = try await vehicleClient.setCabinTemperature(req, metadata: metadata)

        case "defrost_on", "defrost_off":
            var req = Mobilegateway_Protos_HvacDefrostControlRequest()
            req.vehicleID = vehicleId
            req.hvacDefrost = command == "defrost_on" ? .defrostOn : .defrostOff
            _ = try await vehicleClient.hvacDefrostControl(req, metadata: metadata)

        case "max_ac_on", "max_ac_off":
            var req = Mobilegateway_Protos_SetMaxACRequest()
            req.vehicleID = vehicleId
            req.state = command == "max_ac_on" ? .on : .off
            _ = try await vehicleClient.setMaxAC(req, metadata: metadata)

        case "creature_comfort_on", "creature_comfort_off":
            var req = Mobilegateway_Protos_SetCreatureComfortModeRequest()
            req.vehicleID = vehicleId
            req.mode = command == "creature_comfort_on" ? .on : .off
            _ = try await vehicleClient.setCreatureComfortMode(req, metadata: metadata)

        case "steering_heater":
            let lvl: Int = {
                if case let .int(i) = params["level"] { return min(3, max(0, i)) }
                return 0
            }()
            var req = Mobilegateway_Protos_SteeringWheelHeaterRequest()
            req.vehicleID = vehicleId
            switch lvl {
            case 1: req.level = .steeringWheelHeaterLevel1
            case 2: req.level = .steeringWheelHeaterLevel2
            case 3: req.level = .steeringWheelHeaterLevel3
            default: req.level = .off
            }
            _ = try await vehicleClient.steeringWheelHeater(req, metadata: metadata)

        case "seat_climate":
            var req = Mobilegateway_Protos_SeatClimateControlRequest()
            req.vehicleID = vehicleId
            if case let .string(v) = params["driverHeat"] {
                let m = Self.seatMode(v)
                req.driverHeatBackrestZone1 = m
                req.driverHeatBackrestZone3 = m
                req.driverHeatCushionZone2 = m
                req.driverHeatCushionZone4 = m
            }
            if case let .string(v) = params["driverVent"] {
                let m = Self.seatMode(v)
                req.driverVentBackrest = m
                req.driverVentCushion = m
            }
            if case let .string(v) = params["passengerHeat"] {
                let m = Self.seatMode(v)
                req.frontPassengerHeatBackrestZone1 = m
                req.frontPassengerHeatBackrestZone3 = m
                req.frontPassengerHeatCushionZone2 = m
                req.frontPassengerHeatCushionZone4 = m
            }
            if case let .string(v) = params["passengerVent"] {
                let m = Self.seatMode(v)
                req.frontPassengerVentBackrest = m
                req.frontPassengerVentCushion = m
            }
            if case let .string(v) = params["rearLeftHeat"] { req.rearPassengerHeatLeft = Self.seatMode(v) }
            if case let .string(v) = params["rearCenterHeat"] { req.rearPassengerHeatCenter = Self.seatMode(v) }
            if case let .string(v) = params["rearRightHeat"] { req.rearPassengerHeatRight = Self.seatMode(v) }
            _ = try await vehicleClient.seatClimateControl(req, metadata: metadata)

        case "battery_precon_on", "battery_precon_off":
            var req = Mobilegateway_Protos_SetBatteryPreconRequest()
            req.vehicleID = vehicleId
            req.status = command == "battery_precon_on" ? .batteryPreconOn : .batteryPreconOff
            _ = try await vehicleClient.setBatteryPrecon(req, metadata: metadata)

        case "charge_start", "charge_stop":
            var req = Mobilegateway_Protos_ChargeControlRequest()
            req.vehicleID = vehicleId
            req.action = command == "charge_start" ? .start : .stop
            _ = try await vehicleClient.chargeControl(req, metadata: metadata)

        case "set_charge_limit":
            let limit: UInt32 = {
                if case let .int(i) = params["limitPercent"] { return UInt32(min(100, max(50, i))) }
                return 80
            }()
            var req = Mobilegateway_Protos_SetChargeLimitRequest()
            req.vehicleID = vehicleId
            req.limitPercent = limit
            _ = try await vehicleClient.setChargeLimit(req, metadata: metadata)

        case "set_ac_current_limit":
            let amps: Int32 = {
                if case let .int(i) = params["amps"] { return Int32(min(80, max(6, i))) }
                return 48
            }()
            var req = Mobilegateway_Protos_SetACCurrLimitRequest()
            req.vehicleID = vehicleId
            req.acCurrLim = amps
            _ = try await vehicleClient.setACCurrLimit(req, metadata: metadata)

        case "set_charging_schedule":
            var req = Mobilegateway_Protos_UpdateChargingScheduleRequest()
            req.vehicleID = vehicleId
            if case let .bool(b) = params["scheduleOn"] { req.scheduleOn = b }
            if case let .string(s) = params["startTime"] { req.startTime = s } else { req.startTime = "22:00" }
            if case let .string(s) = params["endTime"] { req.endTime = s } else { req.endTime = "06:00" }
            if case let .bool(b) = params["weekdayOn"] { req.weekdayOn = b }
            _ = try await vehicleClient.updateChargingSchedule(req, metadata: metadata)

        case "keyless_driving_on", "keyless_driving_off":
            var req = Mobilegateway_Protos_KeylessDrivingActionRequest()
            req.vehicleID = vehicleId
            req.action = command == "keyless_driving_on" ? .keylessDrivingOn : .keylessDrivingOff
            _ = try await vehicleClient.keylessDrivingAction(req, metadata: metadata)

        case "ride_height":
            let levelStr: String = {
                if case let .string(s) = params["level"] { return s.lowercased() }
                return ""
            }()
            var req = Mobilegateway_Protos_RideHeightControlRequest()
            req.vehicleID = vehicleId
            switch levelStr {
            case "lowest": req.rideHeight = .lowest
            case "low": req.rideHeight = .low
            case "standard": req.rideHeight = .standard
            case "high": req.rideHeight = .high
            case "highest": req.rideHeight = .highest
            default:
                throw LucidClientError.rpcError(code: "INVALID_ARGUMENT", message: "Invalid ride height: \(levelStr)")
            }
            _ = try await vehicleClient.rideHeightControl(req, metadata: metadata)

        case "alarm_on", "alarm_silent", "alarm_off":
            var req = Mobilegateway_Protos_SecurityAlarmControlRequest()
            req.vehicleID = vehicleId
            switch command {
            case "alarm_on": req.mode = .on
            case "alarm_silent": req.mode = .silent
            default: req.mode = .off
            }
            _ = try await vehicleClient.securityAlarmControl(req, metadata: metadata)

        case "sentry_on", "sentry_off":
            var req = Mobilegateway_Protos_SetSentryModeRequest()
            req.vehicleID = vehicleId
            req.state = command == "sentry_on" ? .sentryModeEnabled : .sentryModeDisabled
            _ = try await sentryClient.setSentryMode(req, metadata: metadata)

        case "sentry_deterrence_on", "sentry_deterrence_off":
            var req = Mobilegateway_Protos_SetEnhancedDeterrenceRequest()
            req.vehicleID = vehicleId
            req.state = command == "sentry_deterrence_on" ? .sentryModeEnabled : .sentryModeDisabled
            _ = try await sentryClient.setEnhancedDeterrence(req, metadata: metadata)

        case "sentry_home_on", "sentry_home_off":
            var req = Mobilegateway_Protos_SetSentryModeAtHomeRequest()
            req.vehicleID = vehicleId
            req.state = command == "sentry_home_on" ? .sentryModeEnabled : .sentryModeDisabled
            _ = try await sentryClient.setSentryModeAtHome(req, metadata: metadata)

        case "sentry_work_on", "sentry_work_off":
            var req = Mobilegateway_Protos_SetSentryModeAtWorkRequest()
            req.vehicleID = vehicleId
            req.state = command == "sentry_work_on" ? .sentryModeEnabled : .sentryModeDisabled
            _ = try await sentryClient.setSentryModeAtWork(req, metadata: metadata)

        case "sentry_alarm_off":
            var req = Mobilegateway_Protos_TurnOffSentryAlarmRequest()
            req.vehicleID = vehicleId
            _ = try await sentryClient.turnOffSentryAlarm(req, metadata: metadata)

        case "share_trip":
            guard case let .double(lat) = params["latitude"],
                  case let .double(lon) = params["longitude"] else {
                throw LucidClientError.rpcError(code: "INVALID_ARGUMENT", message: "Valid latitude and longitude are required")
            }
            let name: String = {
                if case let .string(s) = params["name"], !s.isEmpty { return String(s.prefix(120)) }
                return "Shared Destination"
            }()
            let address: String = {
                if case let .string(s) = params["address"], !s.isEmpty { return String(s.prefix(200)) }
                return String(format: "%.5f, %.5f", lat, lon)
            }()
            var wp = Mobilegateway_Protos_Waypoint()
            wp.latitude = lat
            wp.longitude = lon
            wp.address = address
            wp.waypointName = name
            wp.waypointType = .waypoint

            var trip = Mobilegateway_Protos_Trip()
            trip.tripID = UUID().uuidString
            trip.destinationName = name
            trip.createdTimeMs = UInt64(Date().timeIntervalSince1970 * 1000.0)
            trip.sender = "Lucid Gravity iOS"
            trip.waypoints = [wp]

            var req = Mobilegateway_Protos_ShareTripRequest()
            req.vehicleID = vehicleId
            req.trip = trip
            _ = try await tripClient.shareTrip(req, metadata: metadata)

        default:
            throw LucidClientError.rpcError(code: "INVALID_ARGUMENT", message: "Unknown command: \(command)")
        }
    }

    // MARK: Direct Lucid REST Helpers (Auth & Vehicle Polling with rangeProjection)

    private func attemptDirectRestLogin(
        host: String,
        email: String,
        password: String,
        deviceId: String,
        region: LucidRegion
    ) async throws -> LoginResponse? {
        guard let url = URL(string: "https://\(host)/v1/login") else {
            throw LucidClientError.invalidURL("https://\(host)/v1/login")
        }
        let payload: [String: Any] = [
            "username": email,
            "password": password,
            "os": 1,
            "notification_channel_type": 1,
            "notification_device_token": deviceId,
            "locale": "en_US",
            "device_id": deviceId,
            "client_name": "lucid-gravity-ios/1.0.0",
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("python-lucidmotors/1.5.0", forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: req)
        } catch {
            return nil // Fall through to gRPC Login
        }
        guard let http = response as? HTTPURLResponse else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if !(200...299).contains(http.statusCode) {
                throw LucidClientError.serverError(statusCode: http.statusCode, message: "Login failed (HTTP \(http.statusCode))")
            }
            return nil
        }

        if !(200...299).contains(http.statusCode) {
            let msg = (json["message"] as? String) ?? (json["error"] as? String) ?? "Login failed (HTTP \(http.statusCode))"
            if http.statusCode == 401 || http.statusCode == 403 {
                throw LucidClientError.unauthorized(msg)
            }
            throw LucidClientError.serverError(statusCode: http.statusCode, message: msg)
        }

        let sessDict = (json["sessionInfo"] as? [String: Any]) ?? [:]
        let idToken = (sessDict["idToken"] as? String) ?? (sessDict["jwtToken"] as? String) ?? ""
        let refreshToken = (sessDict["refreshToken"] as? String) ?? ""
        let gigyaJwt = (sessDict["gigyaJwt"] as? String) ?? ""
        let jwtExp = Self.jwtExpirySec(idToken)
        let expiry: Double = {
            if jwtExp > 0 { return jwtExp }
            if let num = sessDict["expiryTimeSec"] as? NSNumber { return num.doubleValue }
            if let str = sessDict["expiryTimeSec"] as? String, let d = Double(str) { return d }
            return Date().timeIntervalSince1970 + 300
        }()

        let rawVehicles = (json["userVehicleData"] as? [[String: Any]]) ?? []
        let vehicles = rawVehicles.map(LucidTelemetryNormalizer.normalizeRawVehicle)
        let profileDict = (json["userProfile"] as? [String: Any]) ?? [:]
        let profile = LucidUserProfile(
            firstName: (profileDict["firstName"] as? String) ?? "",
            lastName: (profileDict["lastName"] as? String) ?? "",
            email: (profileDict["email"] as? String) ?? email,
            photoUrl: profileDict["photoUrl"] as? String
        )

        return LoginResponse(
            region: region.rawValue,
            session: LucidSession(
                idToken: idToken,
                refreshToken: refreshToken,
                gigyaJwt: gigyaJwt,
                expiryTimeSec: expiry
            ),
            userProfile: profile,
            vehicles: vehicles
        )
    }

    private func attemptDirectRestVehicles(host: String, idToken: String) async -> (statusCode: Int, vehicles: [LucidVehicle]?) {
        guard let url = URL(string: "https://\(host)/v1/user_vehicles") else { return (-1, nil) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        req.setValue("python-lucidmotors/1.5.0", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await urlSession.data(for: req),
              let http = response as? HTTPURLResponse else {
            return (-1, nil)
        }
        guard (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawVehicles = json["userVehicleData"] as? [[String: Any]] else {
            return (http.statusCode, nil)
        }
        return (http.statusCode, rawVehicles.map(LucidTelemetryNormalizer.normalizeRawVehicle))
    }

    // MARK: gRPC Transport & Auth Plumbing (Single-Loop NIOTS — ~2.7 MiB RAM delta)

    private func withDirectGRPCClient<T: Sendable>(
        host: String,
        body: @Sendable (GRPCClient<HTTP2ClientTransport.TransportServices>) async throws -> T
    ) async throws -> T {
        let elg = NIOTSEventLoopGroup(loopCount: 1)
        do {
            let result = try await withGRPCClient(
                transport: .http2NIOTS(
                    target: .dns(host: host, port: 443),
                    transportSecurity: .tls,
                    eventLoopGroup: elg
                )
            ) { client in
                try await body(client)
            }
            try? await elg.shutdownGracefully()
            return result
        } catch {
            try? await elg.shutdownGracefully()
            throw Self.mapGRPCError(error)
        }
    }

    private func runWithGRPCAuth<T: Sendable>(
        session: LucidSession,
        alreadyRefreshed: Bool,
        region: LucidRegion,
        operation: @escaping @Sendable (GRPCClient<HTTP2ClientTransport.TransportServices>, Metadata) async throws -> T
    ) async throws -> (T, LucidSession) {
        var (sess, refreshed) = alreadyRefreshed
            ? (session, true)
            : try await ensureFreshSession(session: session, region: region)
        let host = Self.host(for: region)

        do {
            let val = try await withDirectGRPCClient(host: host) { client in
                try await operation(client, Self.authMetadata(idToken: sess.idToken))
            }
            return (val, sess)
        } catch let err as LucidClientError {
            if case .unauthorized = err, !sess.refreshToken.isEmpty, !refreshed {
                sess = try await refreshToken(refreshToken: sess.refreshToken, region: region)
                let val = try await withDirectGRPCClient(host: host) { client in
                    try await operation(client, Self.authMetadata(idToken: sess.idToken))
                }
                return (val, sess)
            }
            throw err
        }
    }

    private func ensureFreshSession(session: LucidSession, region: LucidRegion) async throws -> (LucidSession, Bool) {
        let nowSec = Date().timeIntervalSince1970
        let effectiveExp = session.expiryTimeSec > 0 ? session.expiryTimeSec : Self.jwtExpirySec(session.idToken)
        if !session.idToken.isEmpty && effectiveExp > nowSec + 55 {
            var copy = session
            copy.expiryTimeSec = effectiveExp
            return (copy, false)
        }
        if session.refreshToken.isEmpty {
            if !session.idToken.isEmpty {
                return (session, false)
            }
            throw LucidClientError.unauthorized("Session expired. Please sign in again.")
        }
        let next = try await refreshToken(refreshToken: session.refreshToken, region: region)
        return (next, true)
    }

    private func grpcCallWithBackoff<T: Sendable>(
        attempts: Int = 3,
        _ call: () async throws -> T
    ) async throws -> T {
        var lastError: Error?
        for i in 0..<attempts {
            do {
                return try await call()
            } catch let rpcErr as RPCError {
                lastError = rpcErr
                if rpcErr.code == .resourceExhausted && i < attempts - 1 {
                    let delayMs = UInt64(1500 * (1 << i))
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    continue
                }
                throw rpcErr
            } catch {
                throw error
            }
        }
        throw lastError ?? LucidClientError.networkFailure("gRPC call failed")
    }

    private static func authMetadata(idToken: String) -> Metadata {
        var md = Metadata()
        if !idToken.isEmpty {
            md.addString("Bearer \(idToken)", forKey: "authorization")
        }
        return md
    }

    private static func mapGRPCError(_ error: Error) -> LucidClientError {
        if let existing = error as? LucidClientError { return existing }
        if let rpcErr = error as? RPCError {
            let msg = rpcErr.message.isEmpty ? "Lucid gRPC error (\(rpcErr.code))" : rpcErr.message
            switch rpcErr.code {
            case .unauthenticated:
                return .unauthorized(msg)
            case .resourceExhausted:
                return .rateLimited(retryAfterSeconds: nil)
            default:
                return .rpcError(code: "\(rpcErr.code)", message: msg)
            }
        }
        return .networkFailure(error.localizedDescription)
    }

    private static func stableDeviceID(for email: String) -> String {
        let digest = SHA256.hash(data: Data(email.lowercased().utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func jwtExpirySec(_ token: String) -> Double {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return 0 }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = json["exp"] as? NSNumber else {
            return 0
        }
        return exp.doubleValue
    }

    private static func seatMode(_ str: String) -> Mobilegateway_Protos_SeatClimateMode {
        switch str.lowercased() {
        case "off": return .off
        case "low": return .low
        case "medium", "med": return .medium
        case "high": return .high
        default: return .unknown
        }
    }

    private static func protoPowerStateString(_ power: Mobilegateway_Protos_PowerState) -> String {
        switch power {
        case .unknown: return "POWER_STATE_UNKNOWN"
        case .sleep: return "POWER_STATE_SLEEP"
        case .wink: return "POWER_STATE_WINK"
        case .accessory: return "POWER_STATE_ACCESSORY"
        case .drive: return "POWER_STATE_DRIVE"
        case .liveCharge: return "POWER_STATE_LIVE_CHARGE"
        case .sleepCharge: return "POWER_STATE_SLEEP_CHARGE"
        case .liveUpdate: return "POWER_STATE_LIVE_UPDATE"
        case .sleepUpdate: return "POWER_STATE_SLEEP_UPDATE"
        case .cloud1: return "POWER_STATE_CLOUD_1"
        case .cloud2: return "POWER_STATE_CLOUD_2"
        case .monitor: return "POWER_STATE_MONITOR"
        case .UNRECOGNIZED(let raw): return String(raw)
        }
    }

    private static func isSleepingOrUnknownPowerState(_ raw: String) -> Bool {
        let s = raw.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "0" || s == "UNKNOWN" || s == "POWER_STATE_UNKNOWN" { return true }
        return VehicleTelemetryRules.isDeepSleepPowerState(s)
    }

    private static func elapsedMs(since start: Date) -> Int {
        Int((Date().timeIntervalSince(start) * 1000.0).rounded())
    }

    private static func logVehicleRefresh(source: String, vehicles: [LucidVehicle], startedAt: Date) {
        guard let v = vehicles.first else {
            LucidDiagnosticsLog.shared.record(
                category: "refresh",
                event: source,
                durationMs: elapsedMs(since: startedAt),
                details: ["vehicles": "0"]
            )
            return
        }
        LucidDiagnosticsLog.shared.record(
            category: "refresh",
            event: source,
            durationMs: elapsedMs(since: startedAt),
            details: [
                "power": v.system.powerState ?? "nil",
                "gear": v.system.gearPosition ?? "nil",
                "bmsSentinel": String(v.bmsSentinel == true),
                "soc": VehicleTelemetryRules.flooredSoC(v).map(String.init) ?? "nil",
                "hvac": v.hvac.power ?? "nil",
                "precon": v.hvac.preconditionStatus ?? "nil",
                "keep": v.hvac.keepClimateStatus ?? "nil",
                "keepCond": v.hvac.keepClimateCondition ?? "nil",
                "defrost": v.hvac.defrost ?? "nil",
                "maxAc": v.hvac.maxAcStatus ?? "nil",
                "syncSet": v.hvac.syncSet ?? "nil",
                "hvacLtd": v.hvac.hvacLimited ?? "nil",
                "rearDefrost": v.hvac.rearWindowHeating ?? "nil",
                "setTempC": v.hvac.setTemp?.c.map { String(format: "%.2f", $0) } ?? "nil",
                "inTempC": v.cabin.interiorTemp?.c.map { String(format: "%.1f", $0) } ?? "nil",
                "outTempC": v.cabin.exteriorTempGlitch == true ? "glitch" : (v.cabin.exteriorTemp?.c.map { String(format: "%.1f", $0) } ?? "nil"),
                "rawPort": v.body.chargePort ?? "nil",
                "lastUpdatedMs": v.system.lastUpdatedMs.map { String(Int64($0)) } ?? "nil",
            ]
        )
    }
}

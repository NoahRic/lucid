import MapKit
import SwiftUI

enum ControlsSectionMode {
    case all
    case controlsAndSecurity
    case locationOnly
}

struct ControlsView: View {
    @Bindable var viewModel: AppViewModel
    var sectionMode: ControlsSectionMode = .controlsAndSecurity

    @State private var destinationQuery: String = ""

    private let rideHeights = ["lowest", "low", "standard", "high", "highest"]

    private var navTitle: String {
        switch sectionMode {
        case .all: return "Controls"
        case .controlsAndSecurity: return "Controls & Security"
        case .locationOnly: return "Location & Nav"
        }
    }

    var body: some View {
        ZStack {
            LucidTheme.backgroundDeep.ignoresSafeArea()

            if let v = viewModel.currentVehicle {
                ScrollView {
                    VStack(spacing: 16) {
                        if sectionMode == .all || sectionMode == .controlsAndSecurity {
                            airSuspensionAndWindowsCard(vehicle: v)
                            securityAndSentryCard(vehicle: v)
                        }
                        if sectionMode == .all || sectionMode == .locationOnly {
                            locationAndNavigationCard(vehicle: v)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .refreshable {
                    await viewModel.refreshVehicles(silent: false)
                }
            }
        }
        .navigationTitle(navTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Air Suspension & Windows

    private func airSuspensionAndWindowsCard(vehicle v: LucidVehicle) -> some View {
        let currentRide = VehicleTelemetryRules.formatEnumLabel(v.body.rideHeight).lowercased()
        let windowsOpen = VehicleTelemetryRules.isOpenClosure(v.body.allWindows)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Gravity Air Suspension", systemImage: "arrow.up.and.down.circle.fill")
                    .font(.headline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Spacer()
                Text(VehicleTelemetryRules.formatEnumLabel(v.body.rideHeight))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LucidTheme.goldBright)
            }

            HStack(spacing: 6) {
                ForEach(rideHeights, id: \.self) { level in
                    let selected = currentRide == level
                    Button {
                        Task {
                            await viewModel.sendCommand(
                                "ride_height",
                                params: ["level": .string(level)],
                                toastLabel: "Ride height set to \(level.capitalized)"
                            )
                        }
                    } label: {
                        Text(level.capitalized)
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(selected ? LucidTheme.goldSoft : LucidTheme.surfaceSubtle)
                            .foregroundStyle(selected ? LucidTheme.goldBright : LucidTheme.inkSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(selected ? LucidTheme.goldBorder : .clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("All Windows")
                        .font(.subheadline.weight(.semibold))
                    Text(VehicleTelemetryRules.formatEnumLabel(v.body.allWindows))
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button("Vent") {
                        Task { await viewModel.sendCommand("windows_vent", toastLabel: "Venting all windows") }
                    }
                    .buttonStyle(.bordered)
                    .tint(windowsOpen ? LucidTheme.goldBright : .secondary)

                    Button("Close") {
                        Task { await viewModel.sendCommand("windows_close", toastLabel: "Closing all windows") }
                    }
                    .buttonStyle(.bordered)
                    .tint(!windowsOpen ? LucidTheme.goldBright : .secondary)
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.sendCommand("lights_flash", toastLabel: "Flashed headlights") }
                } label: {
                    Label("Flash Lights", systemImage: "light.beacon.max.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(LucidTheme.surfaceSubtle)
                        .foregroundStyle(LucidTheme.inkPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    Task { await viewModel.sendCommand("honk", toastLabel: "Honked horn") }
                } label: {
                    Label("Honk", systemImage: "speaker.wave.3.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(LucidTheme.surfaceSubtle)
                        .foregroundStyle(LucidTheme.inkPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    Task { await viewModel.sendCommand("wakeup", toastLabel: "Wake signal sent") }
                } label: {
                    Label("Wake", systemImage: "sun.max.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(LucidTheme.surfaceSubtle)
                        .foregroundStyle(LucidTheme.inkPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .lucidCard()
    }

    // MARK: Halo Secure (Anti-Theft Protection)

    private func securityAndSentryCard(vehicle v: LucidVehicle) -> some View {
        let haloMode = VehicleTelemetryRules.haloSecureMode(v)
        let haloEnabled = haloMode != .off
        let haloArmed = VehicleTelemetryRules.isHaloSecureArmed(v)
        let haloBusy = viewModel.busyCommands.contains("alarm_on")
            || viewModel.busyCommands.contains("alarm_silent")
            || viewModel.busyCommands.contains("alarm_off")
        let showCameraSentry = VehicleTelemetryRules.isSentrySupported(v)
        let sentryOn = v.sentry.isActive == true
            || VehicleTelemetryRules.isEnumOn(v.sentry.enablement)
            || v.sentry.enablement == "1"
        let deterrenceOn = VehicleTelemetryRules.isEnumOn(v.sentry.enhancedDeterrence)
            || v.sentry.enhancedDeterrence == "1"

        let chipText: String = {
            guard haloEnabled else { return "Off" }
            if haloArmed { return haloMode == .notificationOnly ? "Armed · Silent" : "Armed" }
            return haloMode == .notificationOnly ? "Silent" : "On"
        }()

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Halo Secure")
                    .font(.headline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Spacer()
                if haloBusy {
                    ProgressView()
                        .scaleEffect(0.75)
                } else {
                    StatusChip(
                        text: chipText,
                        symbol: haloEnabled ? "shield.lefthalf.filled" : "shield.slash",
                        tint: haloArmed && haloEnabled ? LucidTheme.sage : (haloEnabled ? LucidTheme.goldBright : LucidTheme.inkSecondary),
                        background: haloArmed && haloEnabled ? LucidTheme.sageSoft : (haloEnabled ? LucidTheme.goldSoft : LucidTheme.surfaceSubtle)
                    )
                }
            }

            Toggle(isOn: Binding(
                get: { haloEnabled },
                set: { next in
                    Task {
                        await viewModel.sendCommand(
                            next ? "alarm_on" : "alarm_off",
                            toastLabel: next ? "Halo Secure enabled" : "Halo Secure disabled"
                        )
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Anti-Theft Protection")
                        .font(.subheadline.weight(.semibold))
                    Text("Shock, tilt & cabin intrusion alerts when parked and locked.")
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                }
            }
            .disabled(haloBusy)

            if haloEnabled {
                Divider()

                VStack(spacing: 10) {
                    haloModeRow(
                        title: "Sound & Mobile Notification",
                        selected: haloMode == .soundAndNotification,
                        disabled: haloBusy
                    ) {
                        Task {
                            await viewModel.sendCommand(
                                "alarm_on",
                                toastLabel: "Halo Secure: Sound & Notification"
                            )
                        }
                    }

                    haloModeRow(
                        title: "Mobile Notification Only",
                        selected: haloMode == .notificationOnly,
                        disabled: haloBusy
                    ) {
                        Task {
                            await viewModel.sendCommand(
                                "alarm_silent",
                                toastLabel: "Halo Secure: Notification Only"
                            )
                        }
                    }
                }
            }

            if showCameraSentry {
                Divider()

                Toggle(isOn: Binding(
                    get: { sentryOn },
                    set: { next in
                        Task {
                            await viewModel.sendCommand(
                                next ? "sentry_on" : "sentry_off",
                                toastLabel: next ? "Sentry recording enabled" : "Sentry recording disabled"
                            )
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Camera Sentry Recording")
                            .font(.subheadline.weight(.semibold))
                        Text("USB: \(VehicleTelemetryRules.formatEnumLabel(v.sentry.usbDriveStatus))")
                            .font(.caption)
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { deterrenceOn },
                    set: { next in
                        Task {
                            await viewModel.sendCommand(
                                next ? "sentry_deterrence_on" : "sentry_deterrence_off",
                                toastLabel: next ? "Enhanced Deterrence enabled" : "Enhanced Deterrence disabled"
                            )
                        }
                    }
                )) {
                    Text("Enhanced Deterrence")
                        .font(.subheadline.weight(.semibold))
                }

                if let reasons = v.sentry.inactiveReasons, !reasons.isEmpty {
                    Text("Inactive reasons: \(reasons.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(LucidTheme.amber)
                }
            }
        }
        .lucidCard()
    }

    private func haloModeRow(
        title: String,
        selected: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.body)
                    .foregroundStyle(selected ? LucidTheme.goldBright : LucidTheme.inkMuted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled || selected)
    }

    // MARK: GPS & Send to Gravity Nav

    private func locationAndNavigationCard(vehicle v: LucidVehicle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Location & Navigation")
                .font(.headline)
                .foregroundStyle(LucidTheme.inkPrimary)

            if let lat = v.gps.latitude, let lon = v.gps.longitude {
                let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                Map(initialPosition: .region(MKCoordinateRegion(
                    center: coord,
                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                ))) {
                    Marker(v.config.nickname ?? "Gravity GT", systemImage: "car.fill", coordinate: coord)
                        .tint(LucidTheme.gold)
                }
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack {
                    Text(String(format: "%.5f, %.5f", lat, lon))
                        .font(.caption.monospaced())
                        .foregroundStyle(LucidTheme.inkSecondary)
                    Spacer()
                    if let url = URL(string: "https://maps.apple.com/?ll=\(lat),\(lon)&q=\((v.config.nickname ?? "Gravity").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Gravity")") {
                        Link("Open in Maps", destination: url)
                            .font(.caption.weight(.semibold))
                    }
                }
            } else {
                Text("GPS coordinates unavailable while asleep.")
                    .font(.caption)
                    .foregroundStyle(LucidTheme.inkSecondary)
            }

            Divider()

            HStack(spacing: 8) {
                TextField("Send coordinates (lat, lon) to Gravity Nav", text: $destinationQuery)
                    .font(.subheadline)
                    .padding(10)
                    .background(LucidTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button("Send") {
                    sendCoordinates()
                }
                .buttonStyle(.borderedProminent)
                .disabled(destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .lucidCard()
    }

    private func sendCoordinates() {
        let parts = destinationQuery.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) else {
            viewModel.showToast("Enter coordinates as: 37.5485, -122.0586", kind: .error)
            return
        }
        Task {
            await viewModel.sendCommand(
                "share_trip",
                params: [
                    "latitude": .double(lat),
                    "longitude": .double(lon),
                    "name": .string("Pinned Destination"),
                    "address": .string(destinationQuery),
                ],
                toastLabel: "Sent destination to Gravity nav"
            )
            destinationQuery = ""
        }
    }
}

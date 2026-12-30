import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined

    var body: some View {
        NavigationStack {
            Form {
                if viewModel.vehicles.count > 1 {
                    Section("Vehicle") {
                        Picker("Active Vehicle", selection: Binding(
                            get: { viewModel.selectedVehicleIndex },
                            set: { viewModel.selectVehicle(index: $0) }
                        )) {
                            ForEach(Array(viewModel.vehicles.enumerated()), id: \.offset) { idx, veh in
                                Text(veh.config.nickname ?? "Lucid \(idx + 1)").tag(idx)
                            }
                        }
                    }
                }

                Section("Display & Appearance") {
                    Picker("Units", selection: Binding(
                        get: { viewModel.prefs.unit },
                        set: { next in viewModel.updatePreferences { $0.unit = next } }
                    )) {
                        ForEach(DistanceUnit.allCases) { u in
                            Text(u.label).tag(u)
                        }
                    }

                    Picker("Theme", selection: Binding(
                        get: { viewModel.prefs.theme },
                        set: { next in viewModel.updatePreferences { $0.theme = next } }
                    )) {
                        ForEach(AppThemePreference.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }

                    Picker("Exterior Paint", selection: Binding(
                        get: { viewModel.prefs.paintOverride },
                        set: { next in viewModel.updatePreferences { $0.paintOverride = next } }
                    )) {
                        ForEach(PaintOverride.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }

                    Picker("Trim Appearance", selection: Binding(
                        get: { viewModel.prefs.appearanceOverride },
                        set: { next in viewModel.updatePreferences { $0.appearanceOverride = next } }
                    )) {
                        ForEach(AppearanceOverride.allCases) { a in
                            Text(a.label).tag(a)
                        }
                    }
                }

                Section {
                    Toggle("Fast Charge 5% Shy of Limit", isOn: Binding(
                        get: { viewModel.prefs.notifyFastChargeNearLimit },
                        set: { next in
                            viewModel.updatePreferences { $0.notifyFastChargeNearLimit = next }
                            if next {
                                Task {
                                    _ = await ChargeNotificationManager.requestAuthorizationIfNeeded()
                                    notificationStatus = await ChargeNotificationManager.authorizationStatus()
                                }
                            }
                        }
                    ))
                    Toggle("Charging Complete (AC & DC)", isOn: Binding(
                        get: { viewModel.prefs.notifyChargeComplete },
                        set: { next in
                            viewModel.updatePreferences { $0.notifyChargeComplete = next }
                            if next {
                                Task {
                                    _ = await ChargeNotificationManager.requestAuthorizationIfNeeded()
                                    notificationStatus = await ChargeNotificationManager.authorizationStatus()
                                }
                            }
                        }
                    ))

                    if notificationStatus == .notDetermined {
                        Button("Enable Notification Permission") {
                            Task {
                                _ = await ChargeNotificationManager.requestAuthorizationIfNeeded()
                                notificationStatus = await ChargeNotificationManager.authorizationStatus()
                            }
                        }
                    } else if notificationStatus == .denied {
                        Button("Notifications Disabled — Open iOS Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .foregroundStyle(LucidTheme.amber)
                    }

                    LabeledContent("APNs Hub", value: SharedStore.shared.apnsStatusText ?? "Not registered yet")
                        .font(.footnote)
                    TextField("home-apns URL", text: Binding(
                        get: { viewModel.prefs.homeApnsURL },
                        set: { next in viewModel.updatePreferences { $0.homeApnsURL = next } }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.footnote)

                    TextField("Trends Hub URL", text: Binding(
                        get: { viewModel.prefs.trendsHubURL },
                        set: { next in viewModel.updatePreferences { $0.trendsHubURL = next } }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.footnote)

                    Button("Re-register APNs Token") {
                        Task {
                            let granted = await ChargeNotificationManager.requestAuthorizationIfNeeded()
                            notificationStatus = await ChargeNotificationManager.authorizationStatus()
                            if granted {
                                UIApplication.shared.registerForRemoteNotifications()
                                if let existing = SharedStore.shared.apnsDeviceToken {
                                    await HomeApnsClient.registerDeviceToken(existing, deviceName: UIDevice.current.name)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Charging Alerts & Push")
                } footer: {
                    Text("Uses local ETA fallbacks on-device plus instant APNs & real-time Dynamic Island updates via your iMac home-apns hub over Tailscale.")
                }

                Section("Wake & Refresh") {
                    Toggle("Auto-Wake on Commands (Skips When Awake)", isOn: Binding(
                        get: { viewModel.prefs.autoWake },
                        set: { next in viewModel.updatePreferences { $0.autoWake = next } }
                    ))
                    Toggle("Wake When Opening App (2m Cooldown)", isOn: Binding(
                        get: { viewModel.prefs.wakeOnOpen },
                        set: { next in viewModel.updatePreferences { $0.wakeOnOpen = next } }
                    ))
                    Toggle("Background Poll While Open (60s)", isOn: Binding(
                        get: { viewModel.prefs.autoRefresh },
                        set: { next in viewModel.updatePreferences { $0.autoRefresh = next } }
                    ))
                }

                Section("Direct Lucid gRPC") {
                    LabeledContent("Transport", value: "gRPC-Swift 2 (Network.framework)")
                    LabeledContent("Endpoint", value: DirectLucidGRPCClient.host(for: viewModel.region))
                        .font(.footnote)
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label("Diagnostics Log", systemImage: "waveform.path.ecg")
                    }
                }

                if viewModel.isDemoMode {
                    Section("Preview Scenarios") {
                        ForEach(DemoScenario.allCases) { scenario in
                            Button(scenario.rawValue) {
                                viewModel.switchDemoScenario(scenario)
                                dismiss()
                            }
                        }
                    }
                }

                if viewModel.isLiveActivityRunning {
                    Section("Live Activity") {
                        Button("End Active Live Activity", role: .destructive) {
                            Task { await viewModel.endAllLiveActivities() }
                        }
                    }
                }

                Section("Account") {
                    if let email = viewModel.userProfile?.email, !email.isEmpty {
                        LabeledContent("Signed In", value: email)
                    }
                    LabeledContent("Region", value: viewModel.region.displayName)
                    Button("Sign Out", role: .destructive) {
                        viewModel.signOut()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                notificationStatus = await ChargeNotificationManager.authorizationStatus()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

import SwiftUI
import UIKit
import UserNotifications

final class GravityNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = GravityNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

final class GravityAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = GravityNotificationDelegate.shared
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        let deviceName = UIDevice.current.name
        Task {
            await HomeApnsClient.registerDeviceToken(hex, deviceName: deviceName)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        SharedStore.shared.apnsStatusText = "Push entitlement pending paid profile"
        LucidDiagnosticsLog.shared.record(
            category: "apns",
            event: "register_device_failed",
            status: "error",
            details: ["error": error.localizedDescription]
        )
    }
}

@main
struct LucidGravityApp: App {
    @UIApplicationDelegateAdaptor(GravityAppDelegate.self) private var appDelegate
    @State private var viewModel = AppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BackgroundRefreshManager.registerIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottom) {
                Group {
                    if viewModel.isSignedIn {
                        MainTabView(viewModel: viewModel)
                    } else {
                        AuthView(viewModel: viewModel)
                    }
                }
                .preferredColorScheme(viewModel.preferredColorScheme)
                .tint(LucidTheme.gold)

                if let toast = viewModel.toast {
                    ToastBanner(toast: toast)
                        .padding(.horizontal, 16)
                        .padding(.bottom, viewModel.isSignedIn ? 62 : 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(100)
                }
            }
            .onOpenURL { url in
                viewModel.handleDeepLink(url)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        if viewModel.isSignedIn && !viewModel.isDemoMode
                            && (viewModel.prefs.notifyFastChargeNearLimit || viewModel.prefs.notifyChargeComplete) {
                            let granted = await ChargeNotificationManager.requestAuthorizationIfNeeded()
                            if granted {
                                await MainActor.run {
                                    UIApplication.shared.registerForRemoteNotifications()
                                }
                            }
                        }
                        await viewModel.handleSceneActive()
                    }
                } else if newPhase == .background {
                    BackgroundRefreshManager.scheduleNextRefresh(liveActivityActive: viewModel.isLiveActivityRunning)
                }
            }
        }
    }
}

private struct ToastBanner: View {
    let toast: ToastMessage

    private var iconName: String {
        switch toast.kind {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private var accentColor: Color {
        switch toast.kind {
        case .success: return LucidTheme.sage
        case .error: return LucidTheme.coral
        case .info: return LucidTheme.goldBright
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .foregroundStyle(accentColor)
                .font(.system(size: 16, weight: .semibold))
            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(LucidTheme.inkPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .background(LucidTheme.surfaceElevated.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accentColor.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
    }
}

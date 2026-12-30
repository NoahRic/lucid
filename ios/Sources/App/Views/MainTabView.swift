import SwiftUI

struct MainTabView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showSettings: Bool = false

    var body: some View {
        OverviewView(viewModel: viewModel, showSettings: $showSettings)
            .sheet(isPresented: $showSettings) {
                SettingsView(viewModel: viewModel)
            }
    }
}

/// Stationary floating top-right pill (Refresh + Settings) pinned above the NavigationStack
/// so pushing/popping drill-down pages never animates or reloads the top-right controls.
struct GravityFloatingNavPill: View {
    let viewModel: AppViewModel
    @Binding var showSettings: Bool
    var alsoSyncExtras: Bool = false

    var body: some View {
        let buttons = HStack(spacing: 4) {
            Button {
                Task {
                    await viewModel.refreshVehicles(silent: false)
                    if alsoSyncExtras {
                        await viewModel.loadExtras()
                    }
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 16, weight: .medium))
                    .symbolEffect(.rotate, value: viewModel.isRefreshing)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh Vehicle")

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .foregroundStyle(LucidTheme.goldBright)
        .padding(.horizontal, 6)
        .frame(height: 44)

        if #available(iOS 26.0, *) {
            buttons
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            buttons
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
        }
    }
}

import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Control Center: Unlock / Lock Toggle

struct LockControlValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        guard let v = SharedStore.shared.currentVehicle() else { return false }
        // Control active state = Unlocked (matches Quick Action highlight)
        return !VehicleTelemetryRules.isLocked(v)
    }
}

struct GravityLockControlWidget: ControlWidget {
    static let kind = "dev.noahric.lucidgravity.control.lock"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: LockControlValueProvider()) { isUnlocked in
            ControlWidgetToggle(
                "Gravity Doors",
                isOn: isUnlocked,
                action: SetLockControlIntent()
            ) { unlocked in
                Label(
                    unlocked ? "Unlocked" : "Locked",
                    systemImage: unlocked ? "lock.open.fill" : "lock.fill"
                )
            }
            .tint(.orange)
        }
        .displayName("Gravity Doors")
        .description("Lock or unlock your Lucid Gravity from Control Center.")
    }
}

// MARK: - Control Center: Cabin Climate Toggle

struct ClimateControlValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        guard let v = SharedStore.shared.currentVehicle() else { return false }
        return VehicleTelemetryRules.isClimateActive(v)
    }
}

struct GravityClimateControlWidget: ControlWidget {
    static let kind = "dev.noahric.lucidgravity.control.climate"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: ClimateControlValueProvider()) { isOn in
            ControlWidgetToggle(
                "Gravity Climate",
                isOn: isOn,
                action: SetClimateControlIntent()
            ) { active in
                Label(
                    active ? "Climate On" : "Climate Off",
                    systemImage: active ? "fan.fill" : "fan"
                )
            }
            .tint(.cyan)
        }
        .displayName("Gravity Climate")
        .description("Start or stop Lucid Gravity cabin preconditioning (defaults to 72°F).")
    }
}

// MARK: - Control Center: Keyless Drive Toggle

struct KeylessControlValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        guard let v = SharedStore.shared.currentVehicle() else { return false }
        return VehicleTelemetryRules.isKeylessActive(v)
    }
}

struct GravityKeylessControlWidget: ControlWidget {
    static let kind = "dev.noahric.lucidgravity.control.keyless"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: KeylessControlValueProvider()) { isOn in
            ControlWidgetToggle(
                "Keyless Drive",
                isOn: isOn,
                action: SetKeylessControlIntent()
            ) { active in
                Label(
                    active ? "Keyless Ready" : "Keyless Off",
                    systemImage: "key.fill"
                )
            }
            .tint(.yellow)
        }
        .displayName("Gravity Keyless Drive")
        .description("Enable or disable Keyless Driving on your Lucid Gravity.")
    }
}

// MARK: - Control Center: Frunk Quick Button

struct GravityFrunkControlWidget: ControlWidget {
    static let kind = "dev.noahric.lucidgravity.control.frunk"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ToggleFrunkIntent()) {
                Label("Gravity Frunk", systemImage: "suv.side.front.open.fill")
            }
        }
        .displayName("Gravity Frunk")
        .description("Open or close the Lucid Gravity power frunk.")
    }
}

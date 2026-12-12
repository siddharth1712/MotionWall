// Whether the Mac is running on battery, kept current by macOS's power source notifications.

import Foundation
import IOKit.ps

final class PowerSource {
    private(set) var onBattery = PowerSource.readOnBattery()
    /// Called on the main thread when the Mac switches between battery and power adapter.
    var onChange: () -> Void = {}
    private var source: CFRunLoopSource?

    init() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let me = Unmanaged<PowerSource>.fromOpaque(context).takeUnretainedValue()
            let now = PowerSource.readOnBattery()
            guard now != me.onBattery else { return }
            me.onBattery = now
            me.onChange()
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    private static func readOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }
}

/// The battery's charge, for the Battery widget.
struct BatteryLevel {
    let percent: Int
    let charging: Bool
    let onPower: Bool

    /// nil on a Mac without a battery.
    static func read() -> BatteryLevel? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return BatteryLevel(percent: Int((Double(current) / Double(max) * 100).rounded()),
                                charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                                onPower: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

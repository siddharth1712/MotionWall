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

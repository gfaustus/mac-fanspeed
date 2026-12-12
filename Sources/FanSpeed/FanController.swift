import Combine
import Foundation

@MainActor
public final class FanController: ObservableObject {
    @Published public private(set) var snapshot: ThermalSnapshot
    @Published public var mode: FanControlMode {
        didSet {
            saveSettings()
            if oldValue != mode {
                lastAppliedRPM = nil
                applyCurrentControlState(force: true)
            }
        }
    }
    @Published public var sensorSource: TemperatureSensorSource {
        didSet {
            saveSettings()
            if oldValue != sensorSource && mode == .curve {
                applyCurrentControlState(force: true)
            }
        }
    }
    @Published public var manualRPM: Double {
        didSet {
            saveSettings()
        }
    }
    @Published public var curve: FanCurve {
        didSet {
            saveSettings()
            if mode == .curve {
                applyCurrentControlState(force: true)
            }
        }
    }
    @Published public var restoreAutomaticOnQuit: Bool {
        didSet {
            saveSettings()
        }
    }
    @Published public var showMenuBarText: Bool {
        didSet {
            saveSettings()
            onStatusBarChange?()
        }
    }
    @Published public private(set) var isHelperInstalled: Bool
    @Published public private(set) var requiresAuthorization: Bool = false
    @Published public private(set) var statusMessage: String = "Monitoring thermal sensors"

    public var onStatusBarChange: (() -> Void)?

    private let hardware: FanHardwareControlling
    private let defaults: UserDefaults
    private var timer: Timer?
    private var lastAppliedRPM: Double?
    private var wasHardwareForced: Bool = false
    private let hysteresisRPM: Double = 35.0

    private enum Keys {
        static let mode = "fanspeed.mode"
        static let sensorSource = "fanspeed.sensorSource"
        static let manualRPM = "fanspeed.manualRPM"
        static let curve = "fanspeed.curve"
        static let restoreAuto = "fanspeed.restoreAuto"
        static let showMenuBarText = "fanspeed.showMenuBarText"
    }

    public init(
        hardware: FanHardwareControlling = SMCClient(),
        defaults: UserDefaults = .standard
    ) {
        self.hardware = hardware
        self.defaults = defaults
        self.isHelperInstalled = hardware.isHelperInstalled

        let initialSnapshot = (try? hardware.readSnapshot()) ?? ThermalSnapshot(
            cpuPeakC: 52.0,
            cpuAverageC: 48.0,
            gpuPeakC: 46.0,
            systemWarmestC: 54.0,
            palmRestC: 32.0,
            fans: [
                FanReading(
                    index: 0,
                    actualRPM: 2400,
                    minimumRPM: 1200,
                    maximumRPM: 7200,
                    targetRPM: 2400,
                    isForcedMode: false
                )
            ]
        )
        self.snapshot = initialSnapshot
        self.wasHardwareForced = initialSnapshot.primaryFan.isForcedMode

        if let rawMode = defaults.string(forKey: Keys.mode),
           let savedMode = FanControlMode(rawValue: rawMode) {
            self.mode = savedMode
        } else {
            self.mode = initialSnapshot.primaryFan.isForcedMode ? .manual : .automatic
        }

        if let rawSource = defaults.string(forKey: Keys.sensorSource),
           let savedSource = TemperatureSensorSource(rawValue: rawSource) {
            self.sensorSource = savedSource
        } else {
            self.sensorSource = .cpuPeak
        }

        let storedManual = defaults.double(forKey: Keys.manualRPM)
        if storedManual > 0 {
            self.manualRPM = min(
                max(storedManual, initialSnapshot.primaryFan.minimumRPM),
                initialSnapshot.primaryFan.maximumRPM
            )
        } else {
            let initialTarget = initialSnapshot.primaryFan.targetRPM > 0
                ? initialSnapshot.primaryFan.targetRPM
                : 3200.0
            self.manualRPM = min(
                max(initialTarget.rounded(), initialSnapshot.primaryFan.minimumRPM),
                initialSnapshot.primaryFan.maximumRPM
            )
        }

        if let curveData = defaults.data(forKey: Keys.curve),
           let decodedCurve = try? JSONDecoder().decode(FanCurve.self, from: curveData) {
            self.curve = decodedCurve
        } else {
            self.curve = FanCurve(points: CurvePreset.balanced.points)
        }

        if defaults.object(forKey: Keys.restoreAuto) != nil {
            self.restoreAutomaticOnQuit = defaults.bool(forKey: Keys.restoreAuto)
        } else {
            self.restoreAutomaticOnQuit = true
        }

        if defaults.object(forKey: Keys.showMenuBarText) != nil {
            self.showMenuBarText = defaults.bool(forKey: Keys.showMenuBarText)
        } else {
            self.showMenuBarText = true
        }

        refresh()
    }

    public var currentSensorTemperatureC: Double {
        snapshot.temperature(for: sensorSource)
    }

    public var computedTargetRPM: Double {
        let fan = snapshot.primaryFan
        switch mode {
        case .automatic:
            return fan.targetRPM
        case .manual:
            return min(max(manualRPM.rounded(), fan.minimumRPM), fan.maximumRPM)
        case .curve:
            return curve.targetRPM(
                forTemperatureC: currentSensorTemperatureC,
                minimumRPM: fan.minimumRPM,
                maximumRPM: fan.maximumRPM
            )
        }
    }

    public var computedSpeedPercent: Double {
        let fan = snapshot.primaryFan
        return FanCurve.percent(
            forRPM: computedTargetRPM,
            minimumRPM: fan.minimumRPM,
            maximumRPM: fan.maximumRPM
        )
    }

    public var menuBarLabel: String {
        let temp = Int(currentSensorTemperatureC.rounded())
        let rpm = Int(snapshot.primaryFan.actualRPM.rounded())
        return "\(temp)°C \(rpm) RPM"
    }

    public func startMonitoring() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    public func shutDown() {
        timer?.invalidate()
        timer = nil
        if restoreAutomaticOnQuit && mode != .automatic {
            try? hardware.applyAutomaticMode()
        }
    }

    public func refresh() {
        do {
            let newSnapshot = try hardware.readSnapshot()
            if wasHardwareForced && !newSnapshot.primaryFan.isForcedMode && mode != .automatic {
                lastAppliedRPM = nil
            }
            wasHardwareForced = newSnapshot.primaryFan.isForcedMode
            snapshot = newSnapshot
            isHelperInstalled = hardware.isHelperInstalled

            switch mode {
            case .automatic:
                if newSnapshot.primaryFan.isForcedMode && !(requiresAuthorization && !isHelperInstalled) {
                    applyCurrentControlState(force: true)
                }
            case .manual:
                if lastAppliedRPM == nil && !(requiresAuthorization && !isHelperInstalled) {
                    applyCurrentControlState(force: true)
                }
            case .curve:
                if !(requiresAuthorization && !isHelperInstalled) {
                    applyCurrentControlState(force: lastAppliedRPM == nil)
                }
            }
            onStatusBarChange?()
        } catch {
            statusMessage = error.localizedDescription
            onStatusBarChange?()
        }
    }

    public func userSelectedMode(_ newMode: FanControlMode) {
        if mode != newMode {
            mode = newMode
        } else {
            applyCurrentControlState(force: true)
        }
        if newMode != .automatic && (requiresAuthorization || !isHelperInstalled) {
            authorizeAndApply()
        }
    }

    public func commitManualRPMFromUI() {
        applyCurrentControlState(force: true)
        if requiresAuthorization || !isHelperInstalled {
            authorizeAndApply()
        } else {
            refresh()
        }
    }

    public func setManualRPM(_ value: Double, applyImmediately: Bool = true) {
        let fan = snapshot.primaryFan
        let clamped = min(max(value.rounded(), fan.minimumRPM), fan.maximumRPM)
        manualRPM = clamped
        if mode != .manual {
            mode = .manual
        } else if applyImmediately {
            applyCurrentControlState(force: true)
        }
    }

    public func setManualPercent(_ percent: Double) {
        let fan = snapshot.primaryFan
        let rpm = FanCurve.rpm(forPercent: percent, minimumRPM: fan.minimumRPM, maximumRPM: fan.maximumRPM)
        setManualRPM(rpm, applyImmediately: true)
    }

    public func applyPreset(_ preset: CurvePreset) {
        curve = FanCurve(points: preset.points)
        if mode != .curve {
            mode = .curve
        }
    }

    public func updateCurvePoint(id: UUID, temperatureC: Double, speedPercent: Double) {
        var updated = curve
        updated.updatePoint(id: id, temperatureC: temperatureC, speedPercent: speedPercent)
        curve = updated
    }

    @discardableResult
    public func addCurvePoint(temperatureC: Double, speedPercent: Double) -> CurvePoint? {
        var updated = curve
        let created = updated.addPoint(temperatureC: temperatureC, speedPercent: speedPercent)
        curve = updated
        return created
    }

    public func removeCurvePoint(id: UUID) {
        var updated = curve
        if updated.removePoint(id: id) {
            curve = updated
        }
    }

    public func authorizeAndApply() {
        let target = computedTargetRPM
        let activeMode = mode
        do {
            try hardware.installHelperAndApply(mode: activeMode, rpm: target)
            isHelperInstalled = hardware.isHelperInstalled
            requiresAuthorization = false
            lastAppliedRPM = target
            statusMessage = "Helper authorized and \(activeMode.title) speed applied"
            refresh()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    public func applyCurrentControlState(force: Bool) {
        let target = computedTargetRPM
        do {
            switch mode {
            case .automatic:
                if snapshot.primaryFan.isForcedMode {
                    try hardware.applyAutomaticMode()
                }
                requiresAuthorization = false
                lastAppliedRPM = nil
                statusMessage = "Automatic system control"
            case .manual:
                try hardware.applyManualSpeed(rpm: target)
                isHelperInstalled = hardware.isHelperInstalled
                requiresAuthorization = false
                lastAppliedRPM = target
                if let updated = try? hardware.readSnapshot() {
                    snapshot = updated
                    wasHardwareForced = updated.primaryFan.isForcedMode
                }
                statusMessage = "Manual target \(Int(target)) RPM active"
            case .curve:
                if !force, let previous = lastAppliedRPM, abs(previous - target) < hysteresisRPM {
                    return
                }
                try hardware.applyManualSpeed(rpm: target)
                isHelperInstalled = hardware.isHelperInstalled
                requiresAuthorization = false
                lastAppliedRPM = target
                if let updated = try? hardware.readSnapshot() {
                    snapshot = updated
                    wasHardwareForced = updated.primaryFan.isForcedMode
                }
                statusMessage = "Graph target \(Int(target)) RPM active"
            }
            onStatusBarChange?()
        } catch SMCError.privilegeRequired {
            requiresAuthorization = true
            statusMessage = "Helper authorization needed"
            onStatusBarChange?()
        } catch {
            statusMessage = error.localizedDescription
            onStatusBarChange?()
        }
    }

    private func saveSettings() {
        defaults.set(mode.rawValue, forKey: Keys.mode)
        defaults.set(sensorSource.rawValue, forKey: Keys.sensorSource)
        defaults.set(manualRPM, forKey: Keys.manualRPM)
        defaults.set(restoreAutomaticOnQuit, forKey: Keys.restoreAuto)
        defaults.set(showMenuBarText, forKey: Keys.showMenuBarText)
        if let encoded = try? JSONEncoder().encode(curve) {
            defaults.set(encoded, forKey: Keys.curve)
        }
    }
}

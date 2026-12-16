import AppKit
import CoreML
import Foundation
import SwiftUI
import Testing
import Vision
@testable import FanSpeed

final class MockFanHardware: FanHardwareControlling, @unchecked Sendable {
    var currentSnapshot: ThermalSnapshot
    var isHelperInstalled: Bool = true
    var shouldThrowPrivilegeRequired: Bool = false
    var autoCallCount: Int = 0
    var appliedManualRPMs: [Double] = []
    var installedHelperCalls: [(FanControlMode, Double)] = []

    init(snapshot: ThermalSnapshot) {
        self.currentSnapshot = snapshot
    }

    func readSnapshot() throws -> ThermalSnapshot {
        currentSnapshot
    }

    func applyAutomaticMode() throws {
        if shouldThrowPrivilegeRequired {
            throw SMCError.privilegeRequired
        }
        autoCallCount += 1
    }

    func applyManualSpeed(rpm: Double) throws {
        if shouldThrowPrivilegeRequired {
            throw SMCError.privilegeRequired
        }
        appliedManualRPMs.append(rpm)
    }

    func installHelperAndApply(mode: FanControlMode, rpm: Double) throws {
        isHelperInstalled = true
        shouldThrowPrivilegeRequired = false
        installedHelperCalls.append((mode, rpm))
        switch mode {
        case .automatic:
            autoCallCount += 1
        case .manual, .curve:
            appliedManualRPMs.append(rpm)
        }
    }
}

@Suite("FanSpeed Tests")
struct FanSpeedTests {
    @Test("FanCurve interpolates piecewise linearly and clamps endpoints")
    func curveInterpolation() {
        let curve = FanCurve(points: [
            CurvePoint(temperatureC: 40, speedPercent: 20),
            CurvePoint(temperatureC: 60, speedPercent: 60),
            CurvePoint(temperatureC: 80, speedPercent: 100)
        ])

        #expect(curve.interpolatedSpeedPercent(forTemperatureC: 30) == 20)
        #expect(curve.interpolatedSpeedPercent(forTemperatureC: 40) == 20)
        #expect(curve.interpolatedSpeedPercent(forTemperatureC: 50) == 40)
        #expect(curve.interpolatedSpeedPercent(forTemperatureC: 60) == 60)
        #expect(curve.interpolatedSpeedPercent(forTemperatureC: 70) == 80)
        #expect(curve.interpolatedSpeedPercent(forTemperatureC: 95) == 100)

        let target50 = curve.targetRPM(forTemperatureC: 50, minimumRPM: 1200, maximumRPM: 7200)
        #expect(target50 == 3600)
    }

    @Test("FanCurve enforces node ordering and count limits")
    func curvePointEditing() {
        var curve = FanCurve(points: [
            CurvePoint(temperatureC: 40, speedPercent: 10),
            CurvePoint(temperatureC: 60, speedPercent: 50),
            CurvePoint(temperatureC: 80, speedPercent: 90)
        ])

        let middleID = curve.points[1].id
        curve.updatePoint(id: middleID, temperatureC: 95, speedPercent: 75)
        #expect(curve.points[1].temperatureC == 79)
        #expect(curve.points[1].speedPercent == 75)

        let added = curve.addPoint(temperatureC: 50, speedPercent: 35)
        #expect(added != nil)
        #expect(curve.points.count == 4)
        #expect(curve.points.map(\.temperatureC) == [40, 50, 79, 80])

        #expect(curve.removePoint(id: middleID) == true)
        #expect(curve.points.count == 3)
    }

    @Test("CurveGraphGeometry round trips coordinates and hit tests nodes")
    func graphGeometry() {
        let geometry = CurveGraphGeometry(canvasSize: CGSize(width: 352, height: 175))
        for temp in stride(from: 30.0, through: 100.0, by: 10.0) {
            for speed in stride(from: 0.0, through: 100.0, by: 25.0) {
                let pt = geometry.position(forTemperatureC: temp, speedPercent: speed)
                #expect(geometry.plotRect.insetBy(dx: -0.5, dy: -0.5).contains(pt))
                let roundTrip = geometry.values(at: pt)
                #expect(abs(roundTrip.temperatureC - temp) <= 1.0)
                #expect(abs(roundTrip.speedPercent - speed) <= 1.0)
            }
        }

        let node = CurvePoint(temperatureC: 58, speedPercent: 42)
        let nodePos = geometry.position(for: node)
        let hit = geometry.nearestPoint(in: [node], to: CGPoint(x: nodePos.x + 5, y: nodePos.y - 4))
        #expect(hit?.id == node.id)
    }

    @Test("FanController switches modes, applies hysteresis, and handles authorization")
    @MainActor
    func controllerBehavior() throws {
        let suiteName = "local.fanspeed.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initialSnapshot = ThermalSnapshot(
            cpuPeakC: 50.0,
            cpuAverageC: 46.0,
            gpuPeakC: 44.0,
            systemWarmestC: 52.0,
            palmRestC: 32.0,
            fans: [
                FanReading(
                    index: 0,
                    actualRPM: 2000,
                    minimumRPM: 1200,
                    maximumRPM: 7200,
                    targetRPM: 2000,
                    isForcedMode: false
                )
            ]
        )

        let mock = MockFanHardware(snapshot: initialSnapshot)
        let controller = FanController(hardware: mock, defaults: defaults)
        #expect(controller.mode == .automatic)

        controller.setManualRPM(4500)
        #expect(controller.mode == .manual)
        #expect(mock.appliedManualRPMs.last == 4500)

        controller.setManualPercent(50)
        #expect(controller.manualRPM == 4200)
        #expect(mock.appliedManualRPMs.last == 4200)

        controller.curve = FanCurve(points: [
            CurvePoint(temperatureC: 40, speedPercent: 0),
            CurvePoint(temperatureC: 80, speedPercent: 100)
        ])
        controller.mode = .curve
        #expect(mock.appliedManualRPMs.last == 2700)

        let countBeforeSmallChange = mock.appliedManualRPMs.count
        mock.currentSnapshot.cpuPeakC = 50.1
        controller.refresh()
        #expect(mock.appliedManualRPMs.count == countBeforeSmallChange)

        mock.currentSnapshot.cpuPeakC = 60.0
        controller.refresh()
        #expect(mock.appliedManualRPMs.count == countBeforeSmallChange)

        for _ in 0..<18 {
            controller.refresh()
        }
        let rampedRPM = try #require(mock.appliedManualRPMs.last)
        #expect(rampedRPM > 2700)
        #expect(rampedRPM <= 4200)

        mock.shouldThrowPrivilegeRequired = true
        controller.setManualRPM(5000)
        #expect(controller.requiresAuthorization == true)

        controller.authorizeAndApply()
        #expect(controller.requiresAuthorization == false)
        #expect(mock.installedHelperCalls.count == 1)

        mock.isHelperInstalled = false
        mock.shouldThrowPrivilegeRequired = true
        controller.userSelectedMode(.manual)
        #expect(mock.installedHelperCalls.count == 2)
        #expect(controller.requiresAuthorization == false)

        controller.shutDown()
        #expect(mock.autoCallCount >= 1)
    }

    @Test("FanController restores saved manual speed on launch and after sleep reset")
    @MainActor
    func manualModePersistenceAndWakeRecovery() throws {
        let suiteName = "local.fanspeed.wake.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(FanControlMode.manual.rawValue, forKey: "fanspeed.mode")
        defaults.set(4000.0, forKey: "fanspeed.manualRPM")

        let unforcedSnapshot = ThermalSnapshot(
            cpuPeakC: 48.0,
            cpuAverageC: 45.0,
            gpuPeakC: 42.0,
            systemWarmestC: 49.0,
            palmRestC: 31.0,
            fans: [
                FanReading(
                    index: 0,
                    actualRPM: 0,
                    minimumRPM: 1200,
                    maximumRPM: 7200,
                    targetRPM: 0,
                    isForcedMode: false
                )
            ]
        )

        let mock = MockFanHardware(snapshot: unforcedSnapshot)
        let controller = FanController(hardware: mock, defaults: defaults)
        #expect(controller.mode == .manual)
        #expect(controller.manualRPM == 4000.0)
        #expect(mock.appliedManualRPMs == [4000.0])

        mock.currentSnapshot = ThermalSnapshot(
            cpuPeakC: 48.0,
            cpuAverageC: 45.0,
            gpuPeakC: 42.0,
            systemWarmestC: 49.0,
            palmRestC: 31.0,
            fans: [
                FanReading(
                    index: 0,
                    actualRPM: 3980,
                    minimumRPM: 1200,
                    maximumRPM: 7200,
                    targetRPM: 4000,
                    isForcedMode: true
                )
            ]
        )
        controller.refresh()
        #expect(mock.appliedManualRPMs.count == 1)

        mock.currentSnapshot = unforcedSnapshot
        controller.refresh()
        #expect(mock.appliedManualRPMs.count == 2)
        #expect(mock.appliedManualRPMs.last == 4000.0)
    }

    @Test("Live AppleSMC reads valid hardware thermal and fan telemetry")
    func liveSMCTelemetry() throws {
        let client = SMCClient()
        let snapshot = try client.readSnapshot()
        #expect(snapshot.cpuPeakC >= 15.0 && snapshot.cpuPeakC <= 120.0)
        #expect(!snapshot.fans.isEmpty)
        let fan = snapshot.primaryFan
        #expect(fan.minimumRPM > 500.0)
        #expect(fan.maximumRPM > fan.minimumRPM)
    }

    @Test("Popover UI renders valid visual snapshots in all three modes")
    @MainActor
    func visualSnapshotRendering() throws {
        let suiteName = "local.fanspeed.render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fanspeed_test_render_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fixture = ThermalSnapshot(
            cpuPeakC: 52, cpuAverageC: 48, gpuPeakC: 44, systemWarmestC: 54, palmRestC: 32,
            fans: [
                FanReading(
                    index: 0, actualRPM: 2400, minimumRPM: 1200, maximumRPM: 7200,
                    targetRPM: 2400, isForcedMode: false
                )
            ]
        )
        let controller = FanController(hardware: MockFanHardware(snapshot: fixture), defaults: defaults)
        for mode in FanControlMode.allCases {
            controller.mode = mode
            let outURL = tempDir.appendingPathComponent("mode_\(mode.rawValue).png")
            let size = try AppDelegate.renderSnapshotPNG(controller: controller, to: outURL, defaults: defaults)
            #expect(size.width >= 380)
            #expect(size.height >= 220)
            let data = try Data(contentsOf: outURL)
            #expect(data.count > 2000)
        }
    }

    @Test("The main popover discloses preferences through Settings", arguments: [true, false])
    @MainActor
    func settingsSubmenuRendering(hasFans: Bool) throws {
        let suiteName = "local.fanspeed.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fan = FanReading(
            index: 0, actualRPM: 2400, minimumRPM: 1200, maximumRPM: 7200,
            targetRPM: 2400, isForcedMode: false
        )
        let fixture = ThermalSnapshot(
            cpuPeakC: 52, cpuAverageC: 48, gpuPeakC: 44, systemWarmestC: 54, palmRestC: 32,
            fans: hasFans ? [fan] : []
        )
        let controller = FanController(hardware: MockFanHardware(snapshot: fixture), defaults: defaults)
        let imageURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(suiteName).png")
        defer { try? FileManager.default.removeItem(at: imageURL) }
        defaults.set(0.65, forKey: FanPopoverView.backgroundOpacityKey)

        func visibleText(showsSettings: Bool) throws -> String {
            _ = try AppDelegate.renderSnapshotPNG(
                controller: controller, to: imageURL, defaults: defaults,
                reduceTransparency: false, showsSettings: showsSettings
            )
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            if #available(macOS 14, *) {
                let cpu = try request.supportedComputeStageDevices[.main]?.first {
                    if case .cpu = $0 { return true }
                    return false
                }
                request.setComputeDevice(cpu, for: .main)
            }
            try VNImageRequestHandler(url: imageURL).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        }

        let main = try visibleText(showsSettings: false)
        let settings = try visibleText(showsSettings: true)
        #expect(main.contains("Settings"))
        #expect(main.contains("Refresh"))
        #expect(settings.contains("Back"))
        #expect(settings.contains("65%"))
        #expect(!settings.contains("Refresh"))
        for label in ["Background Opacity", "Launch at Login", hasFans ? "Show Menu Bar Readings" : "Show Temp in Menu Bar"] {
            #expect(!main.contains(label))
            #expect(settings.contains(label))
        }
        #expect(!main.contains("Restore on Quit"))
        #expect(settings.contains("Restore on Quit") == hasFans)
    }

    @Test(
        "Popover background opacity renders over black and follows accessibility settings",
        arguments: [ColorScheme.dark, .light]
    )
    @MainActor
    func backgroundOpacityRendering(scheme: ColorScheme) throws {
        let suiteName = "local.fanspeed.opacity.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = ThermalSnapshot(
            cpuPeakC: 52, cpuAverageC: 48, gpuPeakC: 44, systemWarmestC: 54, palmRestC: 32, fans: []
        )
        let controller = FanController(hardware: MockFanHardware(snapshot: fixture), defaults: defaults)
        let imageURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(suiteName).png")
        defer { try? FileManager.default.removeItem(at: imageURL) }

        func render(over backdrop: Color, reduceTransparency: Bool = false) throws -> NSBitmapImageRep {
            _ = try AppDelegate.renderSnapshotPNG(
                controller: controller, to: imageURL, defaults: defaults, backdrop: backdrop,
                colorScheme: scheme, reduceTransparency: reduceTransparency
            )
            return try #require(NSBitmapImageRep(data: Data(contentsOf: imageURL)))
        }

        func backgroundRed(in image: NSBitmapImageRep) throws -> CGFloat {
            // Sample the outside padding, away from cards and controls.
            try #require(image.colorAt(x: 8, y: 8)?.usingColorSpace(.sRGB)).redComponent
        }

        func brightestHeaderText(in image: NSBitmapImageRep) -> CGFloat {
            // The dark appearance uses light text. Sample the title away from the icon and temperature pill.
            let scale = image.pixelsWide / 380
            var brightest: CGFloat = 0
            for y in (16 * scale)..<(38 * scale) {
                for x in (54 * scale)..<(166 * scale) {
                    if let red = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent {
                        brightest = max(brightest, red)
                    }
                }
            }
            return brightest
        }

        let solidImage = try render(over: .black)
        let solid = try backgroundRed(in: solidImage)
        let solidOnWhite = try backgroundRed(in: render(over: .white))
        let expectedRange = scheme == .dark ? 0.12...0.22 : 0.90...0.98
        #expect(expectedRange.contains(solid))
        #expect(abs(solid - solidOnWhite) < 0.01)

        defaults.set(0.5, forKey: FanPopoverView.backgroundOpacityKey)
        let halfOpacityImage = try render(over: .black)
        let halfOpacity = try backgroundRed(in: halfOpacityImage)
        #expect(halfOpacity > 0.02 && halfOpacity < solid - 0.03)
        if scheme == .dark {
            let solidText = brightestHeaderText(in: solidImage)
            let halfOpacityText = brightestHeaderText(in: halfOpacityImage)
            #expect(solidText > 0.8)
            #expect(abs(solidText - halfOpacityText) < 0.02)
        }

        defaults.set(0, forKey: FanPopoverView.backgroundOpacityKey)
        let transparent = try backgroundRed(in: render(over: .black))
        let transparentOnWhite = try backgroundRed(in: render(over: .white))
        let reducedTransparency = try backgroundRed(in: render(over: .black, reduceTransparency: true))
        #expect(transparent < 0.01)
        #expect(transparentOnWhite > 0.99)
        #expect(abs(solid - reducedTransparency) < 0.01)
    }

    @Test("FanSmoothingState filters spikes, smooths ramps, and limits RPM slew rate")
    func smoothingAlgorithmBehavior() {
        var state = FanSmoothingState(initialTemperatureC: 50.0)
        let preset = FanSmoothingPreset.standard

        _ = state.recordTemperature(50.0, preset: preset)
        let spikeTemp = state.recordTemperature(75.0, preset: preset)
        #expect(spikeTemp < 52.0)

        let postSpikeTemp = state.recordTemperature(50.0, preset: preset)
        #expect(abs(postSpikeTemp - 50.0) < 1.5)

        let noChange = state.nextTargetRPM(
            desiredRPM: 2760,
            lastAppliedRPM: 2700,
            minimumRPM: 1200,
            maximumRPM: 7200,
            preset: preset,
            forceImmediate: false
        )
        #expect(noChange == nil)

        let stepUp = state.nextTargetRPM(
            desiredRPM: 4500,
            lastAppliedRPM: 2700,
            minimumRPM: 1200,
            maximumRPM: 7200,
            preset: preset,
            forceImmediate: false
        )
        #expect(stepUp == 2700 + preset.maxStepUpRPM)

        let stepDown = state.nextTargetRPM(
            desiredRPM: 1500,
            lastAppliedRPM: 2700,
            minimumRPM: 1200,
            maximumRPM: 7200,
            preset: preset,
            forceImmediate: false
        )
        #expect(stepDown == 2700 - preset.maxStepDownRPM)
        #expect(preset.maxStepDownRPM < preset.maxStepUpRPM)

        for presetCase in CurvePreset.allCases {
            let curve = FanCurve(points: presetCase.points)
            #expect(CurvePreset.matching(curve) == presetCase)
        }
        var customCurve = FanCurve(points: CurvePreset.balanced.points)
        if let firstID = customCurve.points.first?.id {
            customCurve.updatePoint(id: firstID, temperatureC: 44, speedPercent: 28)
            #expect(CurvePreset.matching(customCurve) == nil)
        }

        #expect(ThermalPalette.band(forTemperatureC: 42) == .cool)
        #expect(ThermalPalette.band(forTemperatureC: 62) == .warm)
        #expect(ThermalPalette.band(forTemperatureC: 82) == .hot)
    }

    @Test("Progressive disclosure tabs, display customization, and fanless mode")
    @MainActor
    func progressiveDisclosureAndFanlessMode() throws {
        #expect(FanControlTab.allCases.count <= 3)
        #expect(CustomControlMode.allCases.count <= 3)
        #expect(MenuBarDisplayStyle.allCases.count <= 3)
        #expect(TemperatureSensorSource.allCases.count <= 3)
        #expect(FixedSpeedPreset.allCases.count <= 3)
        #expect(CurvePreset.allCases.count <= 3)
        #expect(FanSmoothingPreset.allCases.count <= 3)

        let suiteName = "local.fanspeed.disclosure.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fanSnapshot = ThermalSnapshot(
            cpuPeakC: 54.0,
            cpuAverageC: 48.0,
            gpuPeakC: 61.0,
            systemWarmestC: 64.0,
            palmRestC: 33.0,
            fans: [
                FanReading(
                    index: 0,
                    actualRPM: 2450,
                    minimumRPM: 1200,
                    maximumRPM: 7200,
                    targetRPM: 2450,
                    isForcedMode: false
                )
            ]
        )

        let mock = MockFanHardware(snapshot: fanSnapshot)
        let controller = FanController(hardware: mock, defaults: defaults)
        #expect(controller.hasFans == true)
        #expect(controller.selectedTab == .auto)

        controller.userSelectedTab(.custom)
        #expect(controller.selectedTab == .custom)
        #expect(controller.mode == .curve)

        controller.userSelectedCustomMode(.fixedSpeed)
        #expect(controller.mode == .manual)
        #expect(controller.lastCustomMode == .fixedSpeed)

        controller.userSelectedTab(.auto)
        #expect(controller.mode == .automatic)
        controller.userSelectedTab(.custom)
        #expect(controller.mode == .manual)

        controller.sensorSource = .gpuPeak
        controller.displayStyle = .temperatureOnly
        #expect(controller.menuBarLabel == "61°C")

        controller.displayStyle = .fanSpeedOnly
        #expect(controller.menuBarLabel == "2450 RPM")

        controller.displayStyle = .both
        #expect(controller.menuBarLabel == "61°C 2450 RPM")

        let fanlessSnapshot = ThermalSnapshot(
            cpuPeakC: 47.0,
            cpuAverageC: 42.0,
            gpuPeakC: 45.0,
            systemWarmestC: 49.0,
            palmRestC: 31.0,
            fans: []
        )
        let fanlessMock = MockFanHardware(snapshot: fanlessSnapshot)
        fanlessMock.isHelperInstalled = false
        let fanlessController = FanController(hardware: fanlessMock, defaults: defaults)
        #expect(fanlessController.hasFans == false)
        #expect(fanlessController.effectiveDisplayStyle == .temperatureOnly)
        #expect(fanlessController.requiresAuthorization == false)
        #expect(fanlessController.menuBarLabel == "45°C")
        #expect(fanlessMock.appliedManualRPMs.isEmpty)
    }

    @Test("User facing strings follow clean punctuation rules")
    func copyCompliance() {
        let strings: [String] =
            FanControlTab.allCases.map(\.title) +
            CustomControlMode.allCases.map(\.title) +
            MenuBarDisplayStyle.allCases.map(\.title) +
            FixedSpeedPreset.allCases.map(\.title) +
            FanControlMode.allCases.flatMap { [$0.title, $0.summary] } +
            TemperatureSensorSource.allCases.map(\.title) +
            FanSmoothingPreset.allCases.map(\.title) +
            CurvePreset.allCases.map(\.title)

        for text in strings {
            #expect(!text.contains(";"))
            #expect(!text.contains("-"))
        }
    }
}

final class MockLoginItemService: LoginItemService {
    var isEnabled: Bool
    var shouldThrow = false
    var registerCount = 0

    init(isEnabled: Bool = false) {
        self.isEnabled = isEnabled
    }

    func register() throws {
        registerCount += 1
        if shouldThrow {
            throw CocoaError(.featureUnsupported)
        }
        isEnabled = true
    }
}

struct LaunchAtLoginDefaultTests {
    private let appURL = URL(fileURLWithPath: "/Applications/FanSpeed.app")

    @Test("First run enables Launch at Login once and then respects the user choice")
    func firstRunEnablesOnce() throws {
        let suiteName = "local.fanspeed.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = MockLoginItemService()
        #expect(LaunchAtLoginDefault.applyIfNeeded(service: service, defaults: defaults, bundleURL: appURL))
        #expect(service.isEnabled)
        #expect(service.registerCount == 1)

        service.isEnabled = false
        #expect(!LaunchAtLoginDefault.applyIfNeeded(service: service, defaults: defaults, bundleURL: appURL))
        #expect(!service.isEnabled)
        #expect(service.registerCount == 1)
    }

    @Test("Registration failure retries on the next launch")
    func failureRetries() throws {
        let suiteName = "local.fanspeed.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = MockLoginItemService()
        service.shouldThrow = true
        #expect(!LaunchAtLoginDefault.applyIfNeeded(service: service, defaults: defaults, bundleURL: appURL))
        service.shouldThrow = false
        #expect(LaunchAtLoginDefault.applyIfNeeded(service: service, defaults: defaults, bundleURL: appURL))
        #expect(service.isEnabled)
    }

    @Test("Upgrades with saved settings keep their login item state")
    func upgradeKeepsState() throws {
        let suiteName = "local.fanspeed.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(FanControlMode.automatic.rawValue, forKey: FanController.modeDefaultsKey)
        let service = MockLoginItemService()
        #expect(!LaunchAtLoginDefault.applyIfNeeded(service: service, defaults: defaults, bundleURL: appURL))
        #expect(service.registerCount == 0)
        #expect(defaults.bool(forKey: LaunchAtLoginDefault.configuredKey))
    }

    @Test("Unbundled runs leave login items untouched")
    func unbundledSkips() throws {
        let suiteName = "local.fanspeed.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = MockLoginItemService()
        let binaryURL = URL(fileURLWithPath: "/tmp/.build/debug")
        #expect(!LaunchAtLoginDefault.applyIfNeeded(service: service, defaults: defaults, bundleURL: binaryURL))
        #expect(service.registerCount == 0)
        #expect(!defaults.bool(forKey: LaunchAtLoginDefault.configuredKey))
    }
}

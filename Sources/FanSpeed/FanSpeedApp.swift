import AppKit
import Foundation

@main
enum FanSpeedApp {
    @MainActor
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())

        if let first = args.first {
            switch first {
            case "apply_auto":
                do {
                    try SMCClient().applyAutomaticMode()
                    return
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }

            case "apply_manual":
                let rpmValue = args.dropFirst().first.flatMap(Double.init) ?? 3000.0
                do {
                    try SMCClient().applyManualSpeed(rpm: rpmValue)
                    return
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }

            case "authorize":
                let rpmValue = args.dropFirst().first.flatMap(Double.init) ?? 3000.0
                do {
                    try SMCClient().installHelperAndApply(mode: .manual, rpm: rpmValue)
                    return
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }

            case "status":
                do {
                    let snapshot = try SMCClient().readSnapshot()
                    let fan = snapshot.primaryFan
                    print("CPU Peak: \(String(format: "%.1f", snapshot.cpuPeakC)) C")
                    print("CPU Average: \(String(format: "%.1f", snapshot.cpuAverageC)) C")
                    print("GPU Peak: \(String(format: "%.1f", snapshot.gpuPeakC)) C")
                    print("System Warmest: \(String(format: "%.1f", snapshot.systemWarmestC)) C")
                    print("Fan 0 Actual: \(Int(fan.actualRPM.rounded())) RPM")
                    print("Fan 0 Target: \(Int(fan.targetRPM.rounded())) RPM")
                    print("Fan 0 Range: \(Int(fan.minimumRPM.rounded())) to \(Int(fan.maximumRPM.rounded())) RPM")
                    print("Fan 0 Mode: \(fan.isForcedMode ? "Manual" : "Automatic")")
                    return
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }

            case "render_previews":
                let outDir = args.dropFirst().first ?? "/tmp/fanspeed_previews"
                do {
                    try renderAllPreviews(to: outDir)
                    return
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }

            default:
                break
            }
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }

    @MainActor
    private static func renderAllPreviews(to directoryPath: String) throws {
        let dirURL = URL(fileURLWithPath: directoryPath)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        guard let suite = UserDefaults(suiteName: "local.fanspeed.preview") else {
            return
        }
        suite.removePersistentDomain(forName: "local.fanspeed.preview")

        let controller = FanController(hardware: SMCClient(), defaults: suite)
        for mode in FanControlMode.allCases {
            controller.mode = mode
            let fileURL = dirURL.appendingPathComponent("preview_\(mode.rawValue).png")
            let pixelSize = try AppDelegate.renderSnapshotPNG(controller: controller, to: fileURL, defaults: suite)
            print("Rendered \(fileURL.path) (\(Int(pixelSize.width))x\(Int(pixelSize.height)))")
        }

        let fanlessController = FanController(hardware: FanlessPreviewHardware(), defaults: suite)
        let fanlessURL = dirURL.appendingPathComponent("preview_fanless.png")
        let fanlessSize = try AppDelegate.renderSnapshotPNG(controller: fanlessController, to: fanlessURL, defaults: suite)
        print("Rendered \(fanlessURL.path) (\(Int(fanlessSize.width))x\(Int(fanlessSize.height)))")
    }
}

private struct FanlessPreviewHardware: FanHardwareControlling {
    var isHelperInstalled: Bool { false }

    func readSnapshot() throws -> ThermalSnapshot {
        ThermalSnapshot(
            cpuPeakC: 44.0,
            cpuAverageC: 39.0,
            gpuPeakC: 41.0,
            systemWarmestC: 46.0,
            palmRestC: 31.0,
            fans: []
        )
    }

    func applyAutomaticMode() throws {}
    func applyManualSpeed(rpm: Double) throws {}
    func installHelperAndApply(mode: FanControlMode, rpm: Double) throws {}
}

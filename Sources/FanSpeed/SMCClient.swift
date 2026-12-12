import Darwin
import Foundation
import IOKit

public protocol FanHardwareControlling: Sendable {
    func readSnapshot() throws -> ThermalSnapshot
    func applyAutomaticMode() throws
    func applyManualSpeed(rpm: Double) throws
    var isHelperInstalled: Bool { get }
    func installHelperAndApply(mode: FanControlMode, rpm: Double) throws
}

public enum SMCError: LocalizedError, Equatable {
    case serviceUnavailable
    case connectionFailed(Int32)
    case keyUnavailable(String)
    case readFailed(String, Int32, UInt8)
    case privilegeRequired
    case writeFailed(String, Int32, UInt8)
    case helperExecutionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .serviceUnavailable:
            "AppleSMC service is unavailable on this Mac."
        case .connectionFailed(let code):
            "Unable to open AppleSMC connection (code \(code))."
        case .keyUnavailable(let key):
            "AppleSMC key \(key) is unavailable on this Mac."
        case .readFailed(let key, let kr, let result):
            "Unable to read AppleSMC key \(key) (kr \(kr), result \(result))."
        case .privilegeRequired:
            "Administrator authorization is required to update fan speed."
        case .writeFailed(let key, let kr, let result):
            "Unable to write AppleSMC key \(key) (kr \(kr), result \(result))."
        case .helperExecutionFailed(let detail):
            detail.isEmpty ? "Unable to run privileged fan helper." : detail
        }
    }
}

public final class SMCClient: FanHardwareControlling, @unchecked Sendable {
    public static let helperDirectory = "/Library/Application Support/FanSpeed"
    public static let helperPath = "/Library/Application Support/FanSpeed/fanspeed_helper"

    private struct SMCKeyData {
        struct Version {
            var major: CChar = 0
            var minor: CChar = 0
            var build: CChar = 0
            var reserved: CChar = 0
            var release: UInt16 = 0
        }

        struct PLimitData {
            var version: UInt16 = 0
            var length: UInt16 = 0
            var cpuPLimit: UInt32 = 0
            var gpuPLimit: UInt32 = 0
            var memPLimit: UInt32 = 0
        }

        struct KeyInfo {
            var dataSize: UInt32 = 0
            var dataType: UInt32 = 0
            var dataAttributes: UInt8 = 0
        }

        var key: UInt32 = 0
        var vers = Version()
        var pLimitData = PLimitData()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    private static let kSMCUserClientOpen: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCWriteKey: UInt8 = 6
    private static let kSMCGetKeyInfo: UInt8 = 9
    private static let kIOReturnNotPrivilegedCode: Int32 = -536870207

    private static let cpuTemperatureKeys: [String] = [
        "Tp2a", "Tp3a", "Tp4a", "Tp5a", "Tp7a", "Tp8a", "Tp9a",
        "Te0a", "Te3a",
        "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b",
        "TC0P", "TC0D", "TC0E", "TC0F"
    ]

    private static let gpuTemperatureKeys: [String] = [
        "Tc0a", "Tc7a", "Tc8a", "Tc9a", "Tcaa",
        "Tg05", "Tg0D", "Tg0P", "Tg0T",
        "TG0P", "TG0D"
    ]

    private static let systemTemperatureKeys: [String] = [
        "TCMb", "TCHP", "TH0B", "TH0T", "TW0P", "TB0T", "TPMP", "TPSP"
    ]

    private static let palmRestTemperatureKeys: [String] = [
        "Ts0P", "Ts1P"
    ]

    public init() {}

    public var isHelperInstalled: Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: Self.helperPath),
              let ownerID = attrs[.ownerAccountID] as? NSNumber,
              let permissions = attrs[.posixPermissions] as? NSNumber else {
            return false
        }
        let isRootOwned = ownerID.intValue == 0
        let hasSetuidBit = (permissions.intValue & 0o4000) != 0
        return isRootOwned && hasSetuidBit && FileManager.default.isExecutableFile(atPath: Self.helperPath)
    }

    public func readSnapshot() throws -> ThermalSnapshot {
        let connection = try openConnection()
        defer { IOServiceClose(connection) }

        let fanCount = max(1, Int((try? readDouble(key: "FNum", connection: connection)) ?? 1.0))
        var fans: [FanReading] = []

        for index in 0..<fanCount {
            let prefix = "F\(index)"
            let actual = (try? readDouble(key: "\(prefix)Ac", connection: connection)) ?? 0.0
            let minimum = (try? readDouble(key: "\(prefix)Mn", connection: connection)) ?? 1200.0
            let maximum = (try? readDouble(key: "\(prefix)Mx", connection: connection)) ?? 7200.0
            let target = (try? readDouble(key: "\(prefix)Tg", connection: connection)) ?? actual

            let isForced: Bool
            if let modeVal = try? readDouble(key: "\(prefix)Md", connection: connection) {
                isForced = Int(modeVal) != 0
            } else if let forceBits = try? readDouble(key: "FS! ", connection: connection) {
                isForced = (Int(forceBits) & (1 << index)) != 0
            } else {
                isForced = false
            }

            fans.append(
                FanReading(
                    index: index,
                    actualRPM: actual,
                    minimumRPM: minimum,
                    maximumRPM: maximum,
                    targetRPM: target,
                    isForcedMode: isForced
                )
            )
        }

        let cpuReadings = readValidTemperatures(keys: Self.cpuTemperatureKeys, connection: connection)
        let gpuReadings = readValidTemperatures(keys: Self.gpuTemperatureKeys, connection: connection)
        let systemReadings = readValidTemperatures(keys: Self.systemTemperatureKeys, connection: connection)
        let palmReadings = readValidTemperatures(keys: Self.palmRestTemperatureKeys, connection: connection)

        let fallbackTemp = systemReadings.max() ?? palmReadings.max() ?? 45.0
        let cpuPeak = cpuReadings.max() ?? fallbackTemp
        let cpuAverage = cpuReadings.isEmpty
            ? cpuPeak
            : (cpuReadings.reduce(0.0, +) / Double(cpuReadings.count))
        let gpuPeak = gpuReadings.max() ?? cpuPeak
        let allTemps = cpuReadings + gpuReadings + systemReadings + palmReadings
        let systemWarmest = allTemps.max() ?? cpuPeak

        return ThermalSnapshot(
            cpuPeakC: cpuPeak,
            cpuAverageC: cpuAverage,
            gpuPeakC: gpuPeak,
            systemWarmestC: systemWarmest,
            palmRestC: palmReadings.max(),
            fans: fans
        )
    }

    public func applyAutomaticMode() throws {
        do {
            try writeFanModeDirect(manual: false, rpm: nil)
        } catch SMCError.privilegeRequired {
            if isHelperInstalled {
                try runHelper(arguments: ["apply_auto"])
            } else {
                throw SMCError.privilegeRequired
            }
        }
    }

    public func applyManualSpeed(rpm: Double) throws {
        do {
            try writeFanModeDirect(manual: true, rpm: rpm)
        } catch SMCError.privilegeRequired {
            if isHelperInstalled {
                try runHelper(arguments: ["apply_manual", String(Int(rpm.rounded()))])
            } else {
                throw SMCError.privilegeRequired
            }
        }
    }

    public func writeFanModeDirect(manual: Bool, rpm: Double?) throws {
        if geteuid() != 0 {
            _ = setuid(0)
            _ = seteuid(0)
        }
        let connection = try openConnection()
        defer { IOServiceClose(connection) }

        let fanCount = max(1, Int((try? readDouble(key: "FNum", connection: connection)) ?? 1.0))
        for index in 0..<fanCount {
            let prefix = "F\(index)"
            let minRPM = (try? readDouble(key: "\(prefix)Mn", connection: connection)) ?? 1200.0
            let maxRPM = (try? readDouble(key: "\(prefix)Mx", connection: connection)) ?? 7200.0

            if manual {
                let clampedRPM = min(max((rpm ?? minRPM).rounded(), minRPM), maxRPM)
                try writeMode(fanIndex: index, manual: true, connection: connection)
                try writeDouble(key: "\(prefix)Tg", value: clampedRPM, connection: connection)
            } else {
                try writeMode(fanIndex: index, manual: false, connection: connection)
            }
        }
    }

    public func installHelperAndApply(mode: FanControlMode, rpm: Double) throws {
        guard let executablePath = Bundle.main.executablePath ?? CommandLine.arguments.first else {
            throw SMCError.helperExecutionFailed("Unable to locate FanSpeed executable path.")
        }

        let resolvedExecutable = URL(fileURLWithPath: executablePath).standardizedFileURL.path
        let applyCommand: String
        switch mode {
        case .automatic:
            applyCommand = "'/Library/Application Support/FanSpeed/fanspeed_helper' apply_auto"
        case .manual, .curve:
            applyCommand = "'/Library/Application Support/FanSpeed/fanspeed_helper' apply_manual \(Int(rpm.rounded()))"
        }

        let shellCommand = [
            "/bin/mkdir -p '/Library/Application Support/FanSpeed'",
            "/bin/cp '\(resolvedExecutable)' '/Library/Application Support/FanSpeed/fanspeed_helper'",
            "/usr/sbin/chown root:wheel '/Library/Application Support/FanSpeed/fanspeed_helper'",
            "/bin/chmod 4755 '/Library/Application Support/FanSpeed/fanspeed_helper'",
            applyCommand
        ].joined(separator: " && ")

        let appleScript = "do shell script \"\(shellCommand)\" with administrator privileges"
        let result = Self.runProcess("/usr/bin/osascript", arguments: ["-e", appleScript])
        if result.status != 0 {
            if result.output.contains("128") {
                return
            }
            throw SMCError.helperExecutionFailed(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func runHelper(arguments: [String]) throws {
        let result = Self.runProcess(Self.helperPath, arguments: arguments)
        guard result.status == 0 else {
            throw SMCError.helperExecutionFailed(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func openConnection() throws -> io_connect_t {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            throw SMCError.serviceUnavailable
        }
        defer { IOObjectRelease(service) }

        var connection: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard kr == kIOReturnSuccess else {
            throw SMCError.connectionFailed(kr)
        }
        return connection
    }

    private func readValidTemperatures(keys: [String], connection: io_connect_t) -> [Double] {
        var values: [Double] = []
        for key in keys {
            if let temp = try? readDouble(key: key, connection: connection),
               temp >= 15.0 && temp <= 125.0 {
                values.append(temp)
            }
        }
        return values
    }

    private func readKeyInfo(key: String, connection: io_connect_t) throws -> SMCKeyData.KeyInfo {
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = Self.fourCC(key)
        input.data8 = Self.kSMCGetKeyInfo
        var outSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCUserClientOpen,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outSize
        )
        guard kr == kIOReturnSuccess, output.result == 0 else {
            throw SMCError.keyUnavailable(key)
        }
        return output.keyInfo
    }

    private func readDouble(key: String, connection: io_connect_t) throws -> Double {
        let info = try readKeyInfo(key: key, connection: connection)
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.data8 = Self.kSMCReadKey
        var outSize = MemoryLayout<SMCKeyData>.stride

        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCUserClientOpen,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outSize
        )
        guard kr == kIOReturnSuccess, output.result == 0 else {
            throw SMCError.readFailed(key, kr, output.result)
        }

        let size = Int(min(info.dataSize, 32))
        var raw = [UInt8](repeating: 0, count: size)
        withUnsafeBytes(of: output.bytes) { buffer in
            for idx in 0..<size {
                raw[idx] = buffer[idx]
            }
        }

        let typeString = Self.fourCCString(info.dataType)
        switch (typeString, size) {
        case ("flt ", 4):
            let floatVal = raw.withUnsafeBytes { $0.load(as: Float.self) }
            return Double(floatVal)
        case ("ui8 ", 1):
            return Double(raw[0])
        case ("ui16", 2):
            let val = (UInt16(raw[0]) << 8) | UInt16(raw[1])
            return Double(val)
        case ("fpe2", 2):
            let val = (UInt16(raw[0]) << 8) | UInt16(raw[1])
            return Double(val) / 4.0
        case ("sp78", 2):
            let signed = Int16(bitPattern: (UInt16(raw[0]) << 8) | UInt16(raw[1]))
            return Double(signed) / 256.0
        default:
            throw SMCError.keyUnavailable(key)
        }
    }

    private func writeMode(fanIndex: Int, manual: Bool, connection: io_connect_t) throws {
        let modeKey = "F\(fanIndex)Md"
        if (try? readKeyInfo(key: modeKey, connection: connection)) != nil {
            try writeDouble(key: modeKey, value: manual ? 1.0 : 0.0, connection: connection)
            return
        }
        let maskKey = "FS! "
        if (try? readKeyInfo(key: maskKey, connection: connection)) != nil {
            let currentMask = Int((try? readDouble(key: maskKey, connection: connection)) ?? 0.0)
            let updatedMask = manual ? (currentMask | (1 << fanIndex)) : (currentMask & ~(1 << fanIndex))
            try writeDouble(key: maskKey, value: Double(updatedMask), connection: connection)
        }
    }

    private func writeDouble(key: String, value: Double, connection: io_connect_t) throws {
        let info = try readKeyInfo(key: key, connection: connection)
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.data8 = Self.kSMCWriteKey

        let typeString = Self.fourCCString(info.dataType)
        let size = Int(min(info.dataSize, 32))
        var encoded: [UInt8] = []

        switch (typeString, size) {
        case ("flt ", 4):
            var floatVal = Float(value)
            encoded = withUnsafeBytes(of: &floatVal) { Array($0) }
        case ("ui8 ", 1):
            encoded = [UInt8(clamping: Int(value.rounded()))]
        case ("ui16", 2):
            let uintVal = UInt16(clamping: Int(value.rounded()))
            encoded = [UInt8((uintVal >> 8) & 0xff), UInt8(uintVal & 0xff)]
        case ("fpe2", 2):
            let fixed = UInt16(clamping: Int((value * 4.0).rounded()))
            encoded = [UInt8((fixed >> 8) & 0xff), UInt8(fixed & 0xff)]
        default:
            throw SMCError.keyUnavailable(key)
        }

        withUnsafeMutableBytes(of: &input.bytes) { buffer in
            for idx in 0..<min(encoded.count, buffer.count) {
                buffer[idx] = encoded[idx]
            }
        }

        var outSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCUserClientOpen,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outSize
        )
        if kr == Self.kIOReturnNotPrivilegedCode {
            throw SMCError.privilegeRequired
        }
        guard kr == kIOReturnSuccess, output.result == 0 else {
            throw SMCError.writeFailed(key, kr, output.result)
        }
    }

    private static func fourCC(_ string: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    private static func fourCCString(_ value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }

    private static func runProcess(_ path: String, arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        } catch {
            return (1, error.localizedDescription)
        }
    }
}

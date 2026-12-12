import Darwin
import Foundation
import IOKit

struct HelperSMCKeyData {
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

final class HelperSMCDriver {
    static let socketPath = "/var/run/fanspeed.sock"
    private static let kSMCUserClientOpen: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCWriteKey: UInt8 = 6
    private static let kSMCGetKeyInfo: UInt8 = 9

    private var connection: io_connect_t = 0
    private var keyInfoCache: [UInt32: HelperSMCKeyData.KeyInfo] = [:]

    deinit {
        closeConnection()
    }

    func ensureConnection() throws -> io_connect_t {
        if connection != 0 {
            return connection
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            throw NSError(domain: "FanSpeedHelper", code: 1, userInfo: [NSLocalizedDescriptionKey: "AppleSMC service unavailable"])
        }
        defer { IOObjectRelease(service) }

        var opened: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &opened)
        guard kr == kIOReturnSuccess, opened != 0 else {
            throw NSError(domain: "FanSpeedHelper", code: Int(kr), userInfo: [NSLocalizedDescriptionKey: "IOServiceOpen failed with code \(kr)"])
        }
        connection = opened
        return opened
    }

    func closeConnection() {
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    func applyManual(rpm: Double) throws -> (mode: Int, targetRPM: Int) {
        let conn = try ensureConnection()
        let fanCount = max(1, Int((try? readDouble(key: "FNum", connection: conn)) ?? 1.0))
        var appliedTarget = Int(rpm.rounded())

        for index in 0..<fanCount {
            let prefix = "F\(index)"
            let minRPM = (try? readDouble(key: "\(prefix)Mn", connection: conn)) ?? 1200.0
            let maxRPM = (try? readDouble(key: "\(prefix)Mx", connection: conn)) ?? 7200.0
            let clamped = min(max(rpm.rounded(), minRPM), maxRPM)
            try writeMode(fanIndex: index, manual: true, connection: conn)
            try writeDouble(key: "\(prefix)Tg", value: clamped, connection: conn)
            if index == 0 {
                appliedTarget = Int(((try? readDouble(key: "\(prefix)Tg", connection: conn)) ?? clamped).rounded())
            }
        }

        let verifiedMode = Int(((try? readDouble(key: "F0Md", connection: conn)) ?? 1.0).rounded())
        return (verifiedMode, appliedTarget)
    }

    func applyAuto() throws -> Int {
        let conn = try ensureConnection()
        let fanCount = max(1, Int((try? readDouble(key: "FNum", connection: conn)) ?? 1.0))
        for index in 0..<fanCount {
            try writeMode(fanIndex: index, manual: false, connection: conn)
        }
        let verifiedMode = Int(((try? readDouble(key: "F0Md", connection: conn)) ?? 0.0).rounded())
        return verifiedMode
    }

    private func writeMode(fanIndex: Int, manual: Bool, connection: io_connect_t) throws {
        let modeKey = "F\(fanIndex)Md"
        if (try? readKeyInfo(key: modeKey, connection: connection)) != nil {
            try writeDouble(key: modeKey, value: manual ? 1.0 : 0.0, connection: connection)
            return
        }
        let lowerModeKey = "F\(fanIndex)md"
        if (try? readKeyInfo(key: lowerModeKey, connection: connection)) != nil {
            try writeDouble(key: lowerModeKey, value: manual ? 1.0 : 0.0, connection: connection)
            return
        }
        let maskKey = "FS! "
        if (try? readKeyInfo(key: maskKey, connection: connection)) != nil {
            let currentMask = Int((try? readDouble(key: maskKey, connection: connection)) ?? 0.0)
            let updatedMask = manual ? (currentMask | (1 << fanIndex)) : (currentMask & ~(1 << fanIndex))
            try writeDouble(key: maskKey, value: Double(updatedMask), connection: connection)
        }
    }

    private func readKeyInfo(key: String, connection: io_connect_t) throws -> HelperSMCKeyData.KeyInfo {
        let code = Self.fourCC(key)
        if let cached = keyInfoCache[code] {
            return cached
        }
        var input = HelperSMCKeyData()
        var output = HelperSMCKeyData()
        input.key = code
        input.data8 = Self.kSMCGetKeyInfo
        var outSize = MemoryLayout<HelperSMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCUserClientOpen,
            &input,
            MemoryLayout<HelperSMCKeyData>.stride,
            &output,
            &outSize
        )
        guard kr == kIOReturnSuccess, output.result == 0 else {
            throw NSError(domain: "FanSpeedHelper", code: Int(output.result), userInfo: [NSLocalizedDescriptionKey: "Key info unavailable for \(key)"])
        }
        keyInfoCache[code] = output.keyInfo
        return output.keyInfo
    }

    private func readDouble(key: String, connection: io_connect_t) throws -> Double {
        let info = try readKeyInfo(key: key, connection: connection)
        var input = HelperSMCKeyData()
        var output = HelperSMCKeyData()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.data8 = Self.kSMCReadKey
        var outSize = MemoryLayout<HelperSMCKeyData>.stride

        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCUserClientOpen,
            &input,
            MemoryLayout<HelperSMCKeyData>.stride,
            &output,
            &outSize
        )
        guard kr == kIOReturnSuccess, output.result == 0 else {
            throw NSError(domain: "FanSpeedHelper", code: Int(output.result), userInfo: [NSLocalizedDescriptionKey: "Read failed for \(key)"])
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
        default:
            throw NSError(domain: "FanSpeedHelper", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported key format \(typeString)"])
        }
    }

    private func writeDouble(key: String, value: Double, connection: io_connect_t) throws {
        let info = try readKeyInfo(key: key, connection: connection)
        var input = HelperSMCKeyData()
        var output = HelperSMCKeyData()
        input.key = Self.fourCC(key)
        input.keyInfo = info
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
            throw NSError(domain: "FanSpeedHelper", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unsupported write format \(typeString)"])
        }

        withUnsafeMutableBytes(of: &input.bytes) { buffer in
            for idx in 0..<min(encoded.count, buffer.count) {
                buffer[idx] = encoded[idx]
            }
        }

        var outSize = MemoryLayout<HelperSMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCUserClientOpen,
            &input,
            MemoryLayout<HelperSMCKeyData>.stride,
            &output,
            &outSize
        )
        guard kr == kIOReturnSuccess, output.result == 0 else {
            throw NSError(
                domain: "FanSpeedHelper",
                code: Int(kr != kIOReturnSuccess ? kr : Int32(output.result)),
                userInfo: [NSLocalizedDescriptionKey: "SMC write failed for \(key) (kr=\(kr) result=\(output.result))"]
            )
        }
    }

    static func fourCC(_ str: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in str.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    static func fourCCString(_ value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "    "
    }
}

func handleCommand(_ rawLine: String, driver: HelperSMCDriver) -> String {
    let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
    guard let verb = parts.first?.uppercased() else {
        return "ERR empty command\n"
    }

    do {
        switch verb {
        case "PING":
            _ = try driver.ensureConnection()
            return "OK\n"
        case "MANUAL":
            guard parts.count > 1, let rpm = Double(parts[1]) else {
                return "ERR invalid rpm\n"
            }
            let result = try driver.applyManual(rpm: rpm)
            return "OK mode=\(result.mode) target=\(result.targetRPM)\n"
        case "AUTO":
            let mode = try driver.applyAuto()
            return "OK mode=\(mode)\n"
        default:
            return "ERR unknown command\n"
        }
    } catch {
        driver.closeConnection()
        return "ERR \(error.localizedDescription)\n"
    }
}

func runSocketServer() -> Never {
    let driver = HelperSMCDriver()
    let socketPath = HelperSMCDriver.socketPath
    unlink(socketPath)

    let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
    guard serverFD >= 0 else {
        fputs("Unable to create UNIX socket\n", stderr)
        exit(1)
    }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
    _ = socketPath.withCString { cStr in
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxPathLen) { dest in
                strncpy(dest, cStr, maxPathLen - 1)
            }
        }
    }

    let bindResult = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard bindResult == 0 else {
        fputs("Unable to bind socket at \(socketPath)\n", stderr)
        close(serverFD)
        exit(1)
    }

    chmod(socketPath, 0o666)
    guard listen(serverFD, 16) == 0 else {
        fputs("Unable to listen on socket\n", stderr)
        close(serverFD)
        exit(1)
    }

    signal(SIGPIPE, SIG_IGN)

    while true {
        var clientAddr = sockaddr_un()
        var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                accept(serverFD, sockPtr, &clientLen)
            }
        }
        if clientFD < 0 {
            continue
        }

        var buffer = [UInt8](repeating: 0, count: 256)
        let bytesRead = read(clientFD, &buffer, buffer.count - 1)
        if bytesRead > 0 {
            let request = String(bytes: buffer.prefix(bytesRead), encoding: .utf8) ?? ""
            let response = handleCommand(request, driver: driver)
            _ = response.withCString { cStr in
                write(clientFD, cStr, strlen(cStr))
            }
        }
        close(clientFD)
    }
}

func sendSocketCommand(_ command: String) -> String? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
    _ = HelperSMCDriver.socketPath.withCString { cStr in
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxPathLen) { dest in
                strncpy(dest, cStr, maxPathLen - 1)
            }
        }
    }

    let connected = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connected == 0 else { return nil }

    let payload = command.hasSuffix("\n") ? command : (command + "\n")
    let wrote = payload.withCString { cStr in
        write(fd, cStr, strlen(cStr))
    }
    guard wrote > 0 else { return nil }

    var buffer = [UInt8](repeating: 0, count: 256)
    let count = read(fd, &buffer, buffer.count - 1)
    guard count > 0 else { return nil }
    return String(bytes: buffer.prefix(count), encoding: .utf8)
}

let args = Array(CommandLine.arguments.dropFirst())
let command = args.first ?? "--daemon"

switch command {
case "--daemon", "daemon":
    runSocketServer()
case "ping":
    if let reply = sendSocketCommand("PING"), reply.hasPrefix("OK") {
        print("OK")
        exit(0)
    }
    exit(1)
case "apply_manual":
    guard args.count > 1, let rpm = Double(args[1]) else {
        fputs("Missing RPM value\n", stderr)
        exit(2)
    }
    if let reply = sendSocketCommand("MANUAL \(Int(rpm.rounded()))"), reply.hasPrefix("OK") {
        exit(0)
    }
    let driver = HelperSMCDriver()
    do {
        _ = try driver.applyManual(rpm: rpm)
        exit(0)
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
case "apply_auto":
    if let reply = sendSocketCommand("AUTO"), reply.hasPrefix("OK") {
        exit(0)
    }
    let driver = HelperSMCDriver()
    do {
        _ = try driver.applyAuto()
        exit(0)
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
default:
    fputs("Usage: fanspeed_helper [daemon | ping | apply_manual <rpm> | apply_auto]\n", stderr)
    exit(2)
}

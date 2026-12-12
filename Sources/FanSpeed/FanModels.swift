import CoreGraphics
import Foundation

public enum FanControlTab: String, CaseIterable, Identifiable, Sendable {
    case auto
    case custom

    public var id: Self { self }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .custom: "Custom"
        }
    }
}

public enum CustomControlMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case tempGraph
    case fixedSpeed

    public var id: Self { self }

    public var title: String {
        switch self {
        case .tempGraph: "Temp Graph"
        case .fixedSpeed: "Fixed Speed"
        }
    }

    public var controlMode: FanControlMode {
        switch self {
        case .tempGraph: .curve
        case .fixedSpeed: .manual
        }
    }
}

public enum FanControlMode: String, Codable, CaseIterable, Equatable, Sendable {
    case automatic
    case manual
    case curve

    public var title: String {
        switch self {
        case .automatic: "Auto"
        case .manual: "Fixed Speed"
        case .curve: "Temp Graph"
        }
    }

    public var summary: String {
        switch self {
        case .automatic:
            "macOS steers fan speed from live system thermals"
        case .manual:
            "Fans hold the exact RPM target you choose"
        case .curve:
            "Fans follow your custom temperature graph in real time"
        }
    }

    public var tab: FanControlTab {
        self == .automatic ? .auto : .custom
    }

    public var customMode: CustomControlMode? {
        switch self {
        case .automatic: nil
        case .manual: .fixedSpeed
        case .curve: .tempGraph
        }
    }
}

public enum FixedSpeedPreset: Int, CaseIterable, Identifiable, Sendable {
    case minimum = 0
    case half = 50
    case maximum = 100

    public var id: Self { self }

    public var percent: Double {
        Double(rawValue)
    }

    public var title: String {
        switch self {
        case .minimum: "Min"
        case .half: "Half"
        case .maximum: "Max"
        }
    }
}

public enum MenuBarDisplayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case temperatureOnly
    case fanSpeedOnly
    case both

    public var id: Self { self }

    public var title: String {
        switch self {
        case .temperatureOnly: "Temp"
        case .fanSpeedOnly: "Fan"
        case .both: "Both"
        }
    }
}

public enum TemperatureSensorSource: String, Codable, CaseIterable, Equatable, Sendable {
    case cpuPeak
    case gpuPeak
    case systemWarmest

    public var title: String {
        switch self {
        case .cpuPeak: "CPU Peak"
        case .gpuPeak: "GPU Peak"
        case .systemWarmest: "System"
        }
    }
}

public enum FanSmoothingPreset: String, Codable, CaseIterable, Equatable, Sendable {
    case responsive
    case standard
    case steady

    public var title: String {
        switch self {
        case .responsive: "Fast"
        case .standard: "Smooth"
        case .steady: "Ultra Smooth"
        }
    }

    public var alphaUp: Double {
        switch self {
        case .responsive: 0.40
        case .standard: 0.22
        case .steady: 0.12
        }
    }

    public var alphaDown: Double {
        switch self {
        case .responsive: 0.20
        case .standard: 0.10
        case .steady: 0.06
        }
    }

    public var deadbandUpRPM: Double {
        switch self {
        case .responsive: 60.0
        case .standard: 90.0
        case .steady: 130.0
        }
    }

    public var deadbandDownRPM: Double {
        switch self {
        case .responsive: 90.0
        case .standard: 140.0
        case .steady: 180.0
        }
    }

    public var maxStepUpRPM: Double {
        switch self {
        case .responsive: 400.0
        case .standard: 220.0
        case .steady: 130.0
        }
    }

    public var maxStepDownRPM: Double {
        switch self {
        case .responsive: 200.0
        case .standard: 110.0
        case .steady: 70.0
        }
    }
}

public struct FanSmoothingState: Sendable, Equatable {
    public static let windowSize: Int = 3

    public private(set) var recentTemperatures: [Double] = []
    public private(set) var smoothedTemperatureC: Double?

    public init(initialTemperatureC: Double? = nil) {
        if let temp = initialTemperatureC {
            self.recentTemperatures = [temp]
            self.smoothedTemperatureC = temp
        }
    }

    public mutating func reset(to temperatureC: Double) {
        recentTemperatures = [temperatureC]
        smoothedTemperatureC = temperatureC
    }

    @discardableResult
    public mutating func recordTemperature(_ rawTemperatureC: Double, preset: FanSmoothingPreset) -> Double {
        recentTemperatures.append(rawTemperatureC)
        if recentTemperatures.count > Self.windowSize {
            recentTemperatures.removeFirst(recentTemperatures.count - Self.windowSize)
        }

        let sorted = recentTemperatures.sorted()
        let median = sorted[sorted.count / 2]
        let filteredInput = 0.75 * median + 0.25 * rawTemperatureC

        guard let previous = smoothedTemperatureC else {
            smoothedTemperatureC = rawTemperatureC
            return rawTemperatureC
        }

        let alpha = filteredInput >= previous ? preset.alphaUp : preset.alphaDown
        let updated = previous + alpha * (filteredInput - previous)
        smoothedTemperatureC = updated
        return updated
    }

    public func nextTargetRPM(
        desiredRPM: Double,
        lastAppliedRPM: Double?,
        minimumRPM: Double,
        maximumRPM: Double,
        preset: FanSmoothingPreset,
        forceImmediate: Bool
    ) -> Double? {
        let clampedDesired = min(max(desiredRPM.rounded(), minimumRPM), maximumRPM)
        guard !forceImmediate, let previous = lastAppliedRPM else {
            return clampedDesired
        }

        let delta = clampedDesired - previous
        if delta > 0 {
            guard delta >= preset.deadbandUpRPM else {
                return nil
            }
            let step = min(delta, preset.maxStepUpRPM)
            return min(max((previous + step).rounded(), minimumRPM), maximumRPM)
        } else if delta < 0 {
            guard abs(delta) >= preset.deadbandDownRPM else {
                return nil
            }
            let step = min(abs(delta), preset.maxStepDownRPM)
            return min(max((previous - step).rounded(), minimumRPM), maximumRPM)
        } else {
            return nil
        }
    }
}

public struct CurvePoint: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var temperatureC: Double
    public var speedPercent: Double

    public static let minTemperatureC: Double = 30.0
    public static let maxTemperatureC: Double = 100.0
    public static let minSpeedPercent: Double = 0.0
    public static let maxSpeedPercent: Double = 100.0

    public init(id: UUID = UUID(), temperatureC: Double, speedPercent: Double) {
        self.id = id
        self.temperatureC = Self.clampTemperature(temperatureC)
        self.speedPercent = Self.clampSpeedPercent(speedPercent)
    }

    public static func clampTemperature(_ value: Double) -> Double {
        min(max(value, minTemperatureC), maxTemperatureC)
    }

    public static func clampSpeedPercent(_ value: Double) -> Double {
        min(max(value, minSpeedPercent), maxSpeedPercent)
    }
}

public enum CurvePreset: String, CaseIterable, Equatable, Sendable {
    case quiet
    case balanced
    case maxCooling

    public var title: String {
        switch self {
        case .quiet: "Quiet"
        case .balanced: "Balanced"
        case .maxCooling: "Max Cooling"
        }
    }

    public var points: [CurvePoint] {
        switch self {
        case .quiet:
            [
                CurvePoint(temperatureC: 40, speedPercent: 0),
                CurvePoint(temperatureC: 60, speedPercent: 20),
                CurvePoint(temperatureC: 75, speedPercent: 55),
                CurvePoint(temperatureC: 90, speedPercent: 100)
            ]
        case .balanced:
            [
                CurvePoint(temperatureC: 40, speedPercent: 15),
                CurvePoint(temperatureC: 58, speedPercent: 42),
                CurvePoint(temperatureC: 72, speedPercent: 75),
                CurvePoint(temperatureC: 85, speedPercent: 100)
            ]
        case .maxCooling:
            [
                CurvePoint(temperatureC: 35, speedPercent: 60),
                CurvePoint(temperatureC: 48, speedPercent: 85),
                CurvePoint(temperatureC: 62, speedPercent: 100),
                CurvePoint(temperatureC: 85, speedPercent: 100)
            ]
        }
    }

    public func matches(_ curve: FanCurve, tolerance: Double = 0.5) -> Bool {
        let presetPoints = points
        let curvePoints = curve.points
        guard presetPoints.count == curvePoints.count else {
            return false
        }
        return zip(presetPoints, curvePoints).allSatisfy { lhs, rhs in
            abs(lhs.temperatureC - rhs.temperatureC) <= tolerance &&
            abs(lhs.speedPercent - rhs.speedPercent) <= tolerance
        }
    }

    public static func matching(_ curve: FanCurve) -> CurvePreset? {
        allCases.first { $0.matches(curve) }
    }
}

public struct FanCurve: Codable, Equatable, Sendable {
    public static let minimumPointCount = 2
    public static let maximumPointCount = 8

    public private(set) var points: [CurvePoint]

    public init(points: [CurvePoint] = CurvePreset.balanced.points) {
        let sorted = points.sorted { $0.temperatureC < $1.temperatureC }
        if sorted.count >= Self.minimumPointCount {
            self.points = Array(sorted.prefix(Self.maximumPointCount))
        } else {
            self.points = CurvePreset.balanced.points
        }
    }

    public func interpolatedSpeedPercent(forTemperatureC temperatureC: Double) -> Double {
        guard let first = points.first, let last = points.last else {
            return 50.0
        }
        if temperatureC <= first.temperatureC {
            return CurvePoint.clampSpeedPercent(first.speedPercent)
        }
        if temperatureC >= last.temperatureC {
            return CurvePoint.clampSpeedPercent(last.speedPercent)
        }

        for index in 0..<(points.count - 1) {
            let left = points[index]
            let right = points[index + 1]
            if temperatureC >= left.temperatureC && temperatureC <= right.temperatureC {
                let span = right.temperatureC - left.temperatureC
                guard span > 0.0001 else {
                    return CurvePoint.clampSpeedPercent(right.speedPercent)
                }
                let fraction = (temperatureC - left.temperatureC) / span
                let rawPercent = left.speedPercent + fraction * (right.speedPercent - left.speedPercent)
                return CurvePoint.clampSpeedPercent(rawPercent)
            }
        }
        return CurvePoint.clampSpeedPercent(last.speedPercent)
    }

    public func targetRPM(forTemperatureC temperatureC: Double, minimumRPM: Double, maximumRPM: Double) -> Double {
        let percent = interpolatedSpeedPercent(forTemperatureC: temperatureC)
        return Self.rpm(forPercent: percent, minimumRPM: minimumRPM, maximumRPM: maximumRPM)
    }

    public static func rpm(forPercent percent: Double, minimumRPM: Double, maximumRPM: Double) -> Double {
        let safeMin = min(minimumRPM, maximumRPM)
        let safeMax = max(minimumRPM, maximumRPM)
        let clampedPercent = CurvePoint.clampSpeedPercent(percent)
        let raw = safeMin + (clampedPercent / 100.0) * (safeMax - safeMin)
        return min(max(raw.rounded(), safeMin), safeMax)
    }

    public static func percent(forRPM rpm: Double, minimumRPM: Double, maximumRPM: Double) -> Double {
        let safeMin = min(minimumRPM, maximumRPM)
        let safeMax = max(minimumRPM, maximumRPM)
        let span = safeMax - safeMin
        guard span > 0.0001 else { return 0.0 }
        let raw = ((rpm - safeMin) / span) * 100.0
        return CurvePoint.clampSpeedPercent(raw)
    }

    public mutating func updatePoint(id: UUID, temperatureC: Double, speedPercent: Double) {
        guard let index = points.firstIndex(where: { $0.id == id }) else { return }
        let minAllowedTemp = index > 0 ? points[index - 1].temperatureC + 1.0 : CurvePoint.minTemperatureC
        let maxAllowedTemp = index < (points.count - 1) ? points[index + 1].temperatureC - 1.0 : CurvePoint.maxTemperatureC
        let clampedTemp = min(max(temperatureC, minAllowedTemp), maxAllowedTemp)
        points[index].temperatureC = CurvePoint.clampTemperature(clampedTemp)
        points[index].speedPercent = CurvePoint.clampSpeedPercent(speedPercent)
    }

    @discardableResult
    public mutating func addPoint(temperatureC: Double, speedPercent: Double) -> CurvePoint? {
        guard points.count < Self.maximumPointCount else { return nil }
        var candidateTemp = CurvePoint.clampTemperature(temperatureC)
        if points.contains(where: { abs($0.temperatureC - candidateTemp) < 1.0 }) {
            candidateTemp = CurvePoint.clampTemperature(candidateTemp + 2.0)
        }
        if points.contains(where: { abs($0.temperatureC - candidateTemp) < 1.0 }) {
            return nil
        }
        let newPoint = CurvePoint(temperatureC: candidateTemp, speedPercent: speedPercent)
        points.append(newPoint)
        points.sort { $0.temperatureC < $1.temperatureC }
        return newPoint
    }

    @discardableResult
    public mutating func removePoint(id: UUID) -> Bool {
        guard points.count > Self.minimumPointCount,
              let index = points.firstIndex(where: { $0.id == id }) else {
            return false
        }
        points.remove(at: index)
        return true
    }
}

public struct FanReading: Codable, Equatable, Identifiable, Sendable {
    public var index: Int
    public var actualRPM: Double
    public var minimumRPM: Double
    public var maximumRPM: Double
    public var targetRPM: Double
    public var isForcedMode: Bool

    public var id: Int { index }

    public init(
        index: Int,
        actualRPM: Double,
        minimumRPM: Double,
        maximumRPM: Double,
        targetRPM: Double,
        isForcedMode: Bool
    ) {
        self.index = index
        self.actualRPM = actualRPM
        self.minimumRPM = minimumRPM
        self.maximumRPM = maximumRPM
        self.targetRPM = targetRPM
        self.isForcedMode = isForcedMode
    }

    public var speedPercent: Double {
        FanCurve.percent(forRPM: actualRPM, minimumRPM: minimumRPM, maximumRPM: maximumRPM)
    }
}

public struct ThermalSnapshot: Codable, Equatable, Sendable {
    public var cpuPeakC: Double
    public var cpuAverageC: Double
    public var gpuPeakC: Double
    public var systemWarmestC: Double
    public var palmRestC: Double?
    public var fans: [FanReading]

    public init(
        cpuPeakC: Double,
        cpuAverageC: Double,
        gpuPeakC: Double,
        systemWarmestC: Double,
        palmRestC: Double?,
        fans: [FanReading]
    ) {
        self.cpuPeakC = cpuPeakC
        self.cpuAverageC = cpuAverageC
        self.gpuPeakC = gpuPeakC
        self.systemWarmestC = systemWarmestC
        self.palmRestC = palmRestC
        self.fans = fans
    }

    public func temperature(for source: TemperatureSensorSource) -> Double {
        switch source {
        case .cpuPeak: cpuPeakC
        case .gpuPeak: gpuPeakC
        case .systemWarmest: systemWarmestC
        }
    }

    public var hasFans: Bool {
        !fans.isEmpty
    }

    public var primaryFan: FanReading {
        fans.first ?? FanReading(
            index: 0,
            actualRPM: 0,
            minimumRPM: 1200,
            maximumRPM: 7200,
            targetRPM: 1200,
            isForcedMode: false
        )
    }
}

public struct CurveGraphGeometry: Sendable {
    public let plotRect: CGRect

    public init(canvasSize: CGSize, leftInset: CGFloat = 38, rightInset: CGFloat = 14, topInset: CGFloat = 14, bottomInset: CGFloat = 26) {
        let width = max(1.0, canvasSize.width - leftInset - rightInset)
        let height = max(1.0, canvasSize.height - topInset - bottomInset)
        self.plotRect = CGRect(x: leftInset, y: topInset, width: width, height: height)
    }

    public func position(forTemperatureC temperatureC: Double, speedPercent: Double) -> CGPoint {
        let clampedTemp = CurvePoint.clampTemperature(temperatureC)
        let clampedSpeed = CurvePoint.clampSpeedPercent(speedPercent)
        let tempFraction = (clampedTemp - CurvePoint.minTemperatureC) / (CurvePoint.maxTemperatureC - CurvePoint.minTemperatureC)
        let speedFraction = (clampedSpeed - CurvePoint.minSpeedPercent) / (CurvePoint.maxSpeedPercent - CurvePoint.minSpeedPercent)
        let x = plotRect.minX + CGFloat(tempFraction) * plotRect.width
        let y = plotRect.maxY - CGFloat(speedFraction) * plotRect.height
        return CGPoint(x: x, y: y)
    }

    public func position(for point: CurvePoint) -> CGPoint {
        position(forTemperatureC: point.temperatureC, speedPercent: point.speedPercent)
    }

    public func values(at location: CGPoint) -> (temperatureC: Double, speedPercent: Double) {
        let xFraction = Double((location.x - plotRect.minX) / max(1.0, plotRect.width))
        let yFraction = Double((plotRect.maxY - location.y) / max(1.0, plotRect.height))
        let temp = CurvePoint.minTemperatureC + xFraction * (CurvePoint.maxTemperatureC - CurvePoint.minTemperatureC)
        let speed = CurvePoint.minSpeedPercent + yFraction * (CurvePoint.maxSpeedPercent - CurvePoint.minSpeedPercent)
        return (
            temperatureC: CurvePoint.clampTemperature(temp.rounded()),
            speedPercent: CurvePoint.clampSpeedPercent(speed.rounded())
        )
    }

    public func nearestPoint(in points: [CurvePoint], to location: CGPoint, maxDistance: CGFloat = 16.0) -> CurvePoint? {
        var best: (point: CurvePoint, distance: CGFloat)?
        for point in points {
            let pos = position(for: point)
            let dist = hypot(pos.x - location.x, pos.y - location.y)
            if dist <= maxDistance {
                if let currentBest = best {
                    if dist < currentBest.distance {
                        best = (point, dist)
                    }
                } else {
                    best = (point, dist)
                }
            }
        }
        return best?.point
    }
}

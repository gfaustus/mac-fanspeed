import AppKit
import ServiceManagement
import SwiftUI

enum ThermalBand {
    case cool
    case warm
    case hot
}

enum ThermalPalette {
    static let warmThresholdC: Double = 55.0
    static let hotThresholdC: Double = 75.0

    static func band(forTemperatureC temperatureC: Double) -> ThermalBand {
        if temperatureC < warmThresholdC {
            return .cool
        } else if temperatureC <= hotThresholdC {
            return .warm
        } else {
            return .hot
        }
    }

    static func color(forTemperatureC temperatureC: Double) -> Color {
        switch band(forTemperatureC: temperatureC) {
        case .cool:
            Color(red: 0.20, green: 0.68, blue: 0.95)
        case .warm:
            Color(red: 1.00, green: 0.62, blue: 0.18)
        case .hot:
            Color(red: 1.00, green: 0.36, blue: 0.32)
        }
    }
}

private struct HUDCard: ViewModifier {
    var padding: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )
    }
}

extension View {
    func hudCard(padding: CGFloat = 10) -> some View {
        modifier(HUDCard(padding: padding))
    }
}

public struct FanPopoverView: View {
    @ObservedObject var controller: FanController
    @State private var manualInputText: String = ""
    @State private var selectedPointID: UUID?
    @State private var launchAtLoginEnabled: Bool = (SMAppService.mainApp.status == .enabled)

    public init(controller: FanController) {
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection

            if controller.hasFans {
                if controller.effectiveDisplayStyle != .temperatureOnly || controller.selectedTab == .custom {
                    tachometerSection
                }
                modePickerSection

                if controller.requiresAuthorization || (!controller.isHelperInstalled && controller.mode != .automatic) {
                    authorizationBanner
                }

                Group {
                    switch controller.mode {
                    case .automatic:
                        automaticModeSection
                    case .manual:
                        manualModeSection
                    case .curve:
                        curveModeSection
                    }
                }
            } else {
                automaticModeSection
                passiveTelemetrySection
            }

            footerSection
        }
        .padding(14)
        .frame(width: 380)
        .animation(.easeInOut(duration: 0.18), value: controller.mode)
        .animation(.easeInOut(duration: 0.18), value: controller.displayStyle)
        .onAppear {
            syncManualText()
            if selectedPointID == nil {
                selectedPointID = controller.curve.points.first?.id
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        }
        .onChange(of: controller.manualRPM) { _ in
            syncManualText()
        }
    }

    private var statusIndicatorColor: Color {
        if !controller.hasFans {
            return .green
        }
        if controller.requiresAuthorization {
            return .orange
        }
        if controller.mode == .automatic {
            return .secondary
        }
        return controller.isHelperInstalled ? .green : .orange
    }

    private var sanitizedStatusMessage: String {
        controller.statusMessage
            .replacingOccurrences(of: ";", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    private var headerIconName: String {
        if !controller.hasFans || controller.effectiveDisplayStyle == .temperatureOnly {
            return "thermometer.medium"
        }
        return controller.mode == .automatic ? "fanblades" : "fanblades.fill"
    }

    private var headerSection: some View {
        let currentTemp = controller.currentSensorTemperatureC
        let tempColor = ThermalPalette.color(forTemperatureC: currentTemp)
        let primaryFan = controller.snapshot.primaryFan

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tempColor.opacity(0.16))
                    .frame(width: 30, height: 30)
                Image(systemName: headerIconName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tempColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(controller.hasFans ? "FanSpeed" : "FanSpeed Thermal")
                    .font(.system(size: 14, weight: .bold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusIndicatorColor)
                        .frame(width: 6, height: 6)
                    Text(sanitizedStatusMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if controller.effectiveDisplayStyle == .fanSpeedOnly && controller.hasFans {
                metricPill(
                    label: "Fan Speed",
                    value: "\(Int(primaryFan.actualRPM.rounded())) RPM",
                    tint: tempColor
                )
            } else {
                metricPill(
                    label: controller.sensorSource.title,
                    value: "\(Int(currentTemp.rounded()))°C",
                    tint: tempColor
                )
            }
        }
    }

    private func metricPill(label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            VStack(alignment: .trailing, spacing: 1) {
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tint.opacity(0.13))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.32), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var tachometerSection: some View {
        let fan = controller.snapshot.primaryFan
        let span = max(fan.maximumRPM - fan.minimumRPM, 1.0)
        let actual = fan.actualRPM
        let target = controller.activeTargetRPM
        let actualFraction = CGFloat(min(max((actual - fan.minimumRPM) / span, 0.0), 1.0))
        let targetFraction = CGFloat(min(max((target - fan.minimumRPM) / span, 0.0), 1.0))
        let tolerance = max(100.0, span * 0.03)
        let delta = target - actual

        let trend: (label: String, symbol: String) = {
            if controller.mode == .automatic || target <= 0 || abs(delta) <= tolerance {
                return ("Holding", "equal")
            } else if delta > 0 {
                return ("Spinning Up", "arrow.up")
            } else {
                return ("Spinning Down", "arrow.down")
            }
        }()

        let fillColor = ThermalPalette.color(forTemperatureC: controller.currentSensorTemperatureC)
        let actualPercent = Int(FanCurve.percent(
            forRPM: actual,
            minimumRPM: fan.minimumRPM,
            maximumRPM: fan.maximumRPM
        ).rounded())

        return VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("Actual")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Label(trend.label, systemImage: trend.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(actual.rounded()))")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("RPM")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 1) {
                    Text("Target")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if controller.mode == .automatic {
                        Text("System")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(Int(target.rounded())) RPM (\(Int(controller.computedSpeedPercent.rounded()))%)")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(fillColor)
                            .monospacedDigit()
                    }
                }
            }

            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.09))
                        .frame(height: 7)

                    Capsule()
                        .fill(fillColor)
                        .frame(width: max(7, width * actualFraction), height: 7)
                        .animation(.easeOut(duration: 0.35), value: actual)

                    if controller.mode != .automatic && target > 0 {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.white)
                            .overlay(
                                RoundedRectangle(cornerRadius: 1.5)
                                    .stroke(Color.black.opacity(0.45), lineWidth: 0.5)
                            )
                            .frame(width: 3, height: 13)
                            .offset(x: min(max(width * targetFraction - 1.5, 0), max(0, width - 3)))
                            .animation(.easeInOut(duration: 0.25), value: target)
                    }
                }
                .frame(height: 13)
            }
            .frame(height: 13)

            HStack {
                Text("\(Int(fan.minimumRPM.rounded())) RPM")
                Spacer()
                Text("\(actualPercent)% of max")
                Spacer()
                Text("\(Int(fan.maximumRPM.rounded())) RPM")
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .hudCard(padding: 10)
    }

    private var modePickerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(
                "Mode",
                selection: Binding(
                    get: { controller.selectedTab },
                    set: { newTab in
                        DispatchQueue.main.async {
                            controller.userSelectedTab(newTab)
                        }
                    }
                )
            ) {
                ForEach(FanControlTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if controller.selectedTab == .custom {
                Picker(
                    "Custom Mode",
                    selection: Binding(
                        get: { controller.activeCustomMode },
                        set: { customMode in
                            DispatchQueue.main.async {
                                controller.userSelectedCustomMode(customMode)
                            }
                        }
                    )
                ) {
                    ForEach(CustomControlMode.allCases) { customMode in
                        Text(customMode.title).tag(customMode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .padding(.horizontal, 36)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Text(controller.mode.summary)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var authorizationBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.orange)
            Text("Grant helper access once to apply direct SMC fan speeds.")
                .font(.system(size: 11, weight: .medium))
            Spacer()
            Button("Authorize") {
                controller.authorizeAndApply()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.13))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        )
    }

    private var automaticModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Thermal Sensors")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Click any card to select active sensor")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                ForEach(TemperatureSensorSource.allCases, id: \.self) { source in
                    sensorCard(
                        source: source,
                        temperatureC: controller.snapshot.temperature(for: source)
                    )
                }
            }
        }
        .hudCard(padding: 10)
    }

    private var passiveTelemetrySection: some View {
        let cpuAvg = controller.snapshot.cpuAverageC
        let palmTemp = controller.snapshot.palmRestC ?? controller.snapshot.cpuAverageC
        let palmLabel = controller.snapshot.palmRestC != nil ? "Palm Rest" : "Thermal Average"

        return VStack(alignment: .leading, spacing: 6) {
            Text("Passive Enclosure Readings")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                HStack {
                    Text("CPU Average")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(cpuAvg.rounded()))°C")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(ThermalPalette.color(forTemperatureC: cpuAvg))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)

                Divider()
                    .frame(height: 14)

                HStack {
                    Text(palmLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(palmTemp.rounded()))°C")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(ThermalPalette.color(forTemperatureC: palmTemp))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .hudCard(padding: 10)
    }

    private func sensorCard(source: TemperatureSensorSource, temperatureC: Double) -> some View {
        let isSelected = (controller.sensorSource == source)
        let fraction = CGFloat(min(max((temperatureC - 30.0) / 70.0, 0.0), 1.0))
        let tint = ThermalPalette.color(forTemperatureC: temperatureC)

        return Button {
            DispatchQueue.main.async {
                controller.sensorSource = source
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text(source.title)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.accentColor)
                    }
                }

                Text("\(Int(temperatureC.rounded()))°C")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(tint)
                            .frame(width: max(4, geo.size.width * fraction))
                    }
                }
                .frame(height: 4)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var manualModeSection: some View {
        let fan = controller.snapshot.primaryFan
        let percent = Int(FanCurve.percent(
            forRPM: controller.manualRPM,
            minimumRPM: fan.minimumRPM,
            maximumRPM: fan.maximumRPM
        ).rounded())

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Target RPM")
                    .font(.system(size: 12, weight: .semibold))

                TextField("RPM", text: $manualInputText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 86)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .onSubmit {
                        commitManualText()
                    }

                Button("Apply") {
                    commitManualText()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()

                Text("\(percent)% of max")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(spacing: 6) {
                manualStepButton(delta: -250, icon: "chevron.down", helpText: "Step Down 250 RPM", fan: fan)

                Slider(
                    value: Binding(
                        get: { controller.manualRPM },
                        set: { newValue in
                            DispatchQueue.main.async {
                                controller.setManualRPM(newValue, applyImmediately: controller.isHelperInstalled)
                            }
                        }
                    ),
                    in: fan.minimumRPM...max(fan.minimumRPM + 100, fan.maximumRPM),
                    step: 50,
                    onEditingChanged: { editing in
                        if !editing {
                            DispatchQueue.main.async {
                                controller.commitManualRPMFromUI()
                            }
                        }
                    }
                )

                manualStepButton(delta: 250, icon: "chevron.up", helpText: "Step Up 250 RPM", fan: fan)
            }

            HStack(spacing: 6) {
                ForEach(FixedSpeedPreset.allCases) { preset in
                    manualPresetButton(preset: preset, fan: fan)
                }
            }
        }
        .hudCard(padding: 10)
    }

    private func manualStepButton(delta: Double, icon: String, helpText: String, fan: FanReading) -> some View {
        Button {
            controller.setManualRPM(controller.manualRPM + delta, applyImmediately: true)
            controller.commitManualRPMFromUI()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(delta < 0 ? controller.manualRPM <= fan.minimumRPM : controller.manualRPM >= fan.maximumRPM)
        .help(helpText)
    }

    @ViewBuilder
    private func manualPresetButton(preset: FixedSpeedPreset, fan: FanReading) -> some View {
        let presetRPM = FanCurve.rpm(
            forPercent: preset.percent,
            minimumRPM: fan.minimumRPM,
            maximumRPM: fan.maximumRPM
        )
        let isActive = abs(controller.manualRPM - presetRPM) <= 50.0

        if isActive {
            Button(preset.title) {
                controller.setManualPercent(preset.percent)
                controller.commitManualRPMFromUI()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
        } else {
            Button(preset.title) {
                controller.setManualPercent(preset.percent)
                controller.commitManualRPMFromUI()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
        }
    }

    private var curveModeSection: some View {
        let fan = controller.snapshot.primaryFan
        let activePreset = CurvePreset.matching(controller.curve)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Picker(
                    "Sensor",
                    selection: Binding(
                        get: { controller.sensorSource },
                        set: { newSource in
                            DispatchQueue.main.async {
                                controller.sensorSource = newSource
                            }
                        }
                    )
                ) {
                    ForEach(TemperatureSensorSource.allCases, id: \.self) { source in
                        Text(source.title).tag(source)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: .infinity)

                Picker(
                    "Smoothing",
                    selection: Binding(
                        get: { controller.smoothingPreset },
                        set: { newPreset in
                            DispatchQueue.main.async {
                                controller.smoothingPreset = newPreset
                            }
                        }
                    )
                ) {
                    ForEach(FanSmoothingPreset.allCases, id: \.self) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
            }

            CurveGraphCanvas(
                curve: controller.curve,
                rawTemperatureC: controller.currentSensorTemperatureC,
                currentTemperatureC: controller.smoothedTemperatureC,
                currentSpeedPercent: controller.computedSpeedPercent,
                selectedPointID: $selectedPointID,
                onPointMoved: { id, temp, speed in
                    controller.updateCurvePoint(id: id, temperatureC: temp, speedPercent: speed)
                },
                onPointAdded: { temp, speed in
                    if let created = controller.addCurvePoint(temperatureC: temp, speedPercent: speed) {
                        selectedPointID = created.id
                    }
                }
            )
            .frame(height: 165)

            selectedPointControls(fan: fan)

            HStack(spacing: 6) {
                Text(activePreset == nil ? "Edited" : "Presets")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)

                ForEach(CurvePreset.allCases, id: \.self) { preset in
                    curvePresetButton(preset: preset, isActive: preset == activePreset)
                }
            }
        }
        .hudCard(padding: 10)
    }

    @ViewBuilder
    private func curvePresetButton(preset: CurvePreset, isActive: Bool) -> some View {
        if isActive {
            Button(preset.title) {
                controller.applyPreset(preset)
                selectedPointID = controller.curve.points.first?.id
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
            .frame(maxWidth: .infinity)
        } else {
            Button(preset.title) {
                controller.applyPreset(preset)
                selectedPointID = controller.curve.points.first?.id
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .frame(maxWidth: .infinity)
        }
    }

    private func selectedPointControls(fan: FanReading) -> some View {
        let points = controller.curve.points
        let activePoint = points.first(where: { $0.id == selectedPointID }) ?? points.first
        let activeIndex = activePoint.flatMap { pt in points.firstIndex(where: { $0.id == pt.id }) } ?? 0

        return VStack(alignment: .leading, spacing: 5) {
            if let point = activePoint {
                let pointRPM = Int(FanCurve.rpm(
                    forPercent: point.speedPercent,
                    minimumRPM: fan.minimumRPM,
                    maximumRPM: fan.maximumRPM
                ).rounded())

                HStack(spacing: 8) {
                    Text("Node \(activeIndex + 1) of \(points.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        Text("\(Int(point.temperatureC.rounded()))°C")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(minWidth: 32, alignment: .trailing)
                        Stepper(
                            "Temperature",
                            onIncrement: {
                                controller.updateCurvePoint(
                                    id: point.id,
                                    temperatureC: point.temperatureC + 1,
                                    speedPercent: point.speedPercent
                                )
                            },
                            onDecrement: {
                                controller.updateCurvePoint(
                                    id: point.id,
                                    temperatureC: point.temperatureC - 1,
                                    speedPercent: point.speedPercent
                                )
                            }
                        )
                        .labelsHidden()
                        .controlSize(.mini)
                    }

                    HStack(spacing: 3) {
                        Text("\(Int(point.speedPercent.rounded()))%")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(minWidth: 30, alignment: .trailing)
                        Stepper(
                            "Fan Speed",
                            onIncrement: {
                                controller.updateCurvePoint(
                                    id: point.id,
                                    temperatureC: point.temperatureC,
                                    speedPercent: point.speedPercent + 5
                                )
                            },
                            onDecrement: {
                                controller.updateCurvePoint(
                                    id: point.id,
                                    temperatureC: point.temperatureC,
                                    speedPercent: point.speedPercent - 5
                                )
                            }
                        )
                        .labelsHidden()
                        .controlSize(.mini)
                    }

                    Text("\(pointRPM) RPM")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(minWidth: 56, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    Text(
                        points.count >= FanCurve.maximumPointCount
                            ? "Node limit reached. Drag any node."
                            : "Click graph to add or drag node."
                    )
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                    Spacer()

                    Button("Add Node") {
                        if let created = controller.addCurvePoint(
                            temperatureC: min(95, point.temperatureC + 8),
                            speedPercent: min(100, point.speedPercent + 15)
                        ) {
                            selectedPointID = created.id
                        }
                    }
                    .controlSize(.mini)
                    .disabled(points.count >= FanCurve.maximumPointCount)

                    Button("Remove") {
                        controller.removeCurvePoint(id: point.id)
                        selectedPointID = controller.curve.points.first?.id
                    }
                    .controlSize(.mini)
                    .disabled(points.count <= FanCurve.minimumPointCount)
                }
            }
        }
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Toggle(controller.hasFans ? "Menu Bar" : "Show Temp in Menu Bar", isOn: $controller.showMenuBarText)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Spacer(minLength: 4)

                if controller.hasFans && controller.showMenuBarText {
                    Picker(
                        "Display",
                        selection: Binding(
                            get: { controller.displayStyle },
                            set: { style in
                                DispatchQueue.main.async {
                                    controller.displayStyle = style
                                }
                            }
                        )
                    ) {
                        ForEach(MenuBarDisplayStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 132)

                    if controller.displayStyle != .fanSpeedOnly && controller.mode == .manual {
                        Picker(
                            "Sensor",
                            selection: Binding(
                                get: { controller.sensorSource },
                                set: { source in
                                    DispatchQueue.main.async {
                                        controller.sensorSource = source
                                    }
                                }
                            )
                        ) {
                            ForEach(TemperatureSensorSource.allCases, id: \.self) { source in
                                Text(source.title).tag(source)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.mini)
                        .frame(width: 96)
                    }
                }
            }

            HStack {
                Toggle("Launch at Login", isOn: Binding(
                    get: { launchAtLoginEnabled },
                    set: { newValue in
                        updateLaunchAtLogin(newValue)
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11))

                if controller.hasFans {
                    Spacer(minLength: 8)
                    Toggle("Restore on Quit", isOn: $controller.restoreAutomaticOnQuit)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button {
                    controller.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .controlSize(.small)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .controlSize(.small)
            }
        }
        .hudCard(padding: 8)
    }

    private func syncManualText() {
        manualInputText = String(Int(controller.manualRPM.rounded()))
    }

    private func commitManualText() {
        let filtered = manualInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Double(filtered) {
            controller.setManualRPM(parsed, applyImmediately: true)
            controller.commitManualRPMFromUI()
            syncManualText()
        } else {
            syncManualText()
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            // Keep current status on error
        }
        launchAtLoginEnabled = (service.status == .enabled)
    }
}

public struct CurveGraphCanvas: View {
    public let curve: FanCurve
    public let rawTemperatureC: Double
    public let currentTemperatureC: Double
    public let currentSpeedPercent: Double
    @Binding public var selectedPointID: UUID?
    public var onPointMoved: (UUID, Double, Double) -> Void
    public var onPointAdded: (Double, Double) -> Void

    @State private var draggingPointID: UUID?

    public init(
        curve: FanCurve,
        rawTemperatureC: Double? = nil,
        currentTemperatureC: Double,
        currentSpeedPercent: Double,
        selectedPointID: Binding<UUID?>,
        onPointMoved: @escaping (UUID, Double, Double) -> Void,
        onPointAdded: @escaping (Double, Double) -> Void
    ) {
        self.curve = curve
        self.rawTemperatureC = rawTemperatureC ?? currentTemperatureC
        self.currentTemperatureC = currentTemperatureC
        self.currentSpeedPercent = currentSpeedPercent
        self._selectedPointID = selectedPointID
        self.onPointMoved = onPointMoved
        self.onPointAdded = onPointAdded
    }

    public var body: some View {
        GeometryReader { proxy in
            let geometry = CurveGraphGeometry(canvasSize: proxy.size)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))

                Canvas { context, size in
                    let geo = CurveGraphGeometry(canvasSize: size)
                    drawGrid(context: &context, geometry: geo)
                    drawRawTemperatureMarker(context: &context, geometry: geo)
                    drawCurveAreaAndLine(context: &context, geometry: geo)
                    drawCurrentOperatingMarker(context: &context, geometry: geo)
                    drawControlNodes(context: &context, geometry: geo)
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if draggingPointID == nil {
                                if let hit = geometry.nearestPoint(in: curve.points, to: value.startLocation, maxDistance: 18) {
                                    draggingPointID = hit.id
                                    selectedPointID = hit.id
                                }
                            }
                            if let activeID = draggingPointID {
                                let converted = geometry.values(at: value.location)
                                onPointMoved(activeID, converted.temperatureC, converted.speedPercent)
                            }
                        }
                        .onEnded { value in
                            if draggingPointID == nil {
                                let dist = hypot(value.location.x - value.startLocation.x, value.location.y - value.startLocation.y)
                                if dist < 4.0 {
                                    if let hit = geometry.nearestPoint(in: curve.points, to: value.location, maxDistance: 18) {
                                        selectedPointID = hit.id
                                    } else if geometry.plotRect.contains(value.location) {
                                        let converted = geometry.values(at: value.location)
                                        onPointAdded(converted.temperatureC, converted.speedPercent)
                                    }
                                }
                            }
                            draggingPointID = nil
                        }
                )
            }
        }
    }

    private func drawGrid(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        let plot = geometry.plotRect
        let speedTicks: [Double] = [0, 25, 50, 75, 100]
        let tempTicks: [Double] = [30, 45, 60, 75, 90, 100]

        for speed in speedTicks {
            let pos = geometry.position(forTemperatureC: CurvePoint.minTemperatureC, speedPercent: speed)
            var path = Path()
            path.move(to: CGPoint(x: plot.minX, y: pos.y))
            path.addLine(to: CGPoint(x: plot.maxX, y: pos.y))
            context.stroke(path, with: .color(.primary.opacity(0.10)), lineWidth: 1)

            let label = Text("\(Int(speed))%")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)
            context.draw(label, at: CGPoint(x: plot.minX - 18, y: pos.y), anchor: .center)
        }

        for temp in tempTicks {
            let pos = geometry.position(forTemperatureC: temp, speedPercent: 0)
            var path = Path()
            path.move(to: CGPoint(x: pos.x, y: plot.minY))
            path.addLine(to: CGPoint(x: pos.x, y: plot.maxY))
            context.stroke(path, with: .color(.primary.opacity(0.10)), lineWidth: 1)

            let label = Text("\(Int(temp))°")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)
            context.draw(label, at: CGPoint(x: pos.x, y: plot.maxY + 12), anchor: .center)
        }
    }

    private func drawRawTemperatureMarker(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        let plot = geometry.plotRect
        let rawX = geometry.position(forTemperatureC: rawTemperatureC, speedPercent: 0).x
        let smoothX = geometry.position(forTemperatureC: currentTemperatureC, speedPercent: 0).x

        var rawLine = Path()
        rawLine.move(to: CGPoint(x: rawX, y: plot.minY))
        rawLine.addLine(to: CGPoint(x: rawX, y: plot.maxY))
        context.stroke(
            rawLine,
            with: .color(.primary.opacity(0.25)),
            style: StrokeStyle(lineWidth: 1.0, dash: [2, 3])
        )

        if abs(rawTemperatureC - currentTemperatureC) >= 0.8 {
            var gapBar = Path()
            gapBar.move(to: CGPoint(x: min(rawX, smoothX), y: plot.minY + 4))
            gapBar.addLine(to: CGPoint(x: max(rawX, smoothX), y: plot.minY + 4))
            context.stroke(
                gapBar,
                with: .color(ThermalPalette.color(forTemperatureC: rawTemperatureC).opacity(0.45)),
                style: StrokeStyle(lineWidth: 3.0, lineCap: .round)
            )
        }
    }

    private func drawCurveAreaAndLine(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        guard let first = curve.points.first, let last = curve.points.last else { return }
        let plot = geometry.plotRect
        let leftEdge = geometry.position(forTemperatureC: CurvePoint.minTemperatureC, speedPercent: first.speedPercent)
        let rightEdge = geometry.position(forTemperatureC: CurvePoint.maxTemperatureC, speedPercent: last.speedPercent)

        var linePath = Path()
        linePath.move(to: leftEdge)
        for point in curve.points {
            linePath.addLine(to: geometry.position(for: point))
        }
        linePath.addLine(to: rightEdge)

        var areaPath = linePath
        areaPath.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
        areaPath.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
        areaPath.closeSubpath()

        let coolColor = ThermalPalette.color(forTemperatureC: 40)
        let warmColor = ThermalPalette.color(forTemperatureC: 65)
        let hotColor = ThermalPalette.color(forTemperatureC: 85)

        context.fill(
            areaPath,
            with: .linearGradient(
                Gradient(colors: [
                    coolColor.opacity(0.22),
                    warmColor.opacity(0.24),
                    hotColor.opacity(0.28)
                ]),
                startPoint: CGPoint(x: plot.minX, y: plot.midY),
                endPoint: CGPoint(x: plot.maxX, y: plot.midY)
            )
        )
        context.stroke(
            linePath,
            with: .linearGradient(
                Gradient(colors: [coolColor, warmColor, hotColor]),
                startPoint: CGPoint(x: plot.minX, y: plot.midY),
                endPoint: CGPoint(x: plot.maxX, y: plot.midY)
            ),
            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawCurrentOperatingMarker(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        let plot = geometry.plotRect
        let markerPos = geometry.position(forTemperatureC: currentTemperatureC, speedPercent: currentSpeedPercent)
        let markerColor = ThermalPalette.color(forTemperatureC: currentTemperatureC)

        var guideLine = Path()
        guideLine.move(to: CGPoint(x: markerPos.x, y: markerPos.y))
        guideLine.addLine(to: CGPoint(x: markerPos.x, y: plot.maxY))
        context.stroke(
            guideLine,
            with: .color(markerColor.opacity(0.55)),
            style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
        )

        let outerHalo = CGRect(x: markerPos.x - 9, y: markerPos.y - 9, width: 18, height: 18)
        context.fill(Path(ellipseIn: outerHalo), with: .color(markerColor.opacity(0.16)))

        let innerHalo = CGRect(x: markerPos.x - 6, y: markerPos.y - 6, width: 12, height: 12)
        context.fill(Path(ellipseIn: innerHalo), with: .color(markerColor.opacity(0.28)))

        let dotRect = CGRect(x: markerPos.x - 4, y: markerPos.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: dotRect), with: .color(markerColor))
        context.stroke(Path(ellipseIn: dotRect), with: .color(.white), lineWidth: 1.5)
    }

    private func drawControlNodes(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        for point in curve.points {
            let pos = geometry.position(for: point)
            let isSelected = (point.id == selectedPointID)
            let radius: CGFloat = isSelected ? 6.0 : 4.8
            let nodeRect = CGRect(x: pos.x - radius, y: pos.y - radius, width: radius * 2, height: radius * 2)

            if isSelected {
                let haloRect = nodeRect.insetBy(dx: -3.5, dy: -3.5)
                context.fill(Path(ellipseIn: haloRect), with: .color(Color.accentColor.opacity(0.25)))
                context.fill(Path(ellipseIn: nodeRect), with: .color(Color.accentColor))
                context.stroke(Path(ellipseIn: nodeRect), with: .color(.white), lineWidth: 2.0)
            } else {
                context.fill(Path(ellipseIn: nodeRect), with: .color(.white))
                context.stroke(Path(ellipseIn: nodeRect), with: .color(Color.primary.opacity(0.65)), lineWidth: 1.8)
            }
        }
    }
}

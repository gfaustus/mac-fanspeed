import AppKit
import ServiceManagement
import SwiftUI

enum ThermalBand {
    case cool
    case warm
    case hot
}

enum HUDStyle {
    static let accent = Color(red: 0.42, green: 0.56, blue: 0.72)
    static let surface = Color.primary.opacity(0.045)
    static let elevatedSurface = Color.primary.opacity(0.07)
    static let activeFill = Color.primary.opacity(0.14)
    static let hairline = Color.primary.opacity(0.09)
    static let activeBorder = Color.primary.opacity(0.24)
    static let track = Color.primary.opacity(0.09)

    static func background(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.16, green: 0.17, blue: 0.18)
            : Color(red: 0.95, green: 0.95, blue: 0.96)
    }
}

enum ThermalPalette {
    static let warmThresholdC: Double = 55.0
    static let hotThresholdC: Double = 75.0
    static let hotIndicator = Color(red: 0.85, green: 0.48, blue: 0.38)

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
        case .cool, .warm:
            HUDStyle.accent
        case .hot:
            hotIndicator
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
                    .fill(HUDStyle.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(HUDStyle.hairline, lineWidth: 0.5)
            )
    }
}

private struct HUDCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(configuration.isOn ? HUDStyle.accent : HUDStyle.elevatedSurface)
                        .frame(width: 14, height: 14)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(
                            configuration.isOn ? HUDStyle.accent.opacity(0.9) : Color.primary.opacity(0.18),
                            lineWidth: 0.8
                        )
                        .frame(width: 14, height: 14)
                    if configuration.isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
                configuration.label
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    func hudCard(padding: CGFloat = 10) -> some View {
        modifier(HUDCard(padding: padding))
    }
}

@MainActor
final class FanPopoverNavigation: ObservableObject {
    @Published var showsSettings = false
}

public struct FanPopoverView: View {
    static let backgroundOpacityKey = "fanspeed.popoverBackgroundOpacity"

    @ObservedObject var controller: FanController
    @StateObject private var navigation: FanPopoverNavigation
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @AppStorage(Self.backgroundOpacityKey) private var backgroundOpacity = 1.0
    @State private var manualInputText: String = ""
    @State private var selectedPointID: UUID?
    @State private var launchAtLoginEnabled: Bool = (SMAppService.mainApp.status == .enabled)

    private let reduceTransparencyOverride: Bool?

    private var reduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    private var effectiveBackgroundOpacity: Double {
        reduceTransparency ? 1 : min(max(backgroundOpacity, 0), 1)
    }

    public init(controller: FanController) {
        self.init(controller: controller, reduceTransparencyOverride: nil)
    }

    init(
        controller: FanController,
        reduceTransparencyOverride: Bool?,
        navigation: FanPopoverNavigation? = nil
    ) {
        self.controller = controller
        self.reduceTransparencyOverride = reduceTransparencyOverride
        _navigation = StateObject(wrappedValue: navigation ?? FanPopoverNavigation())
    }

    public var body: some View {
        Group {
            if navigation.showsSettings {
                settingsSection
            } else {
                mainSection
            }
        }
        .padding(14)
        .frame(width: 380)
        .background(HUDStyle.background(for: colorScheme).opacity(effectiveBackgroundOpacity))
        .animation(.easeInOut(duration: 0.18), value: controller.mode)
        .animation(.easeInOut(duration: 0.18), value: controller.displayStyle)
        .onAppear {
            syncManualText()
            if selectedPointID == nil {
                selectedPointID = controller.curve.points.first?.id
            }
        }
        .onChange(of: controller.manualRPM) { _ in
            syncManualText()
        }
    }

    private var mainSection: some View {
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
    }

    private var statusIndicatorColor: Color {
        if !controller.hasFans {
            return HUDStyle.accent
        }
        if controller.requiresAuthorization {
            return ThermalPalette.hotIndicator
        }
        if controller.mode == .automatic {
            return .secondary
        }
        return controller.isHelperInstalled ? HUDStyle.accent : ThermalPalette.hotIndicator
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
        let primaryFan = controller.snapshot.primaryFan

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(HUDStyle.elevatedSurface)
                    .frame(width: 30, height: 30)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(HUDStyle.hairline, lineWidth: 0.5)
                    .frame(width: 30, height: 30)
                Image(systemName: headerIconName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.85))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(controller.hasFans ? "FanSpeed" : "FanSpeed Thermal")
                    .font(.system(size: 13, weight: .semibold))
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
                    isHot: false
                )
            } else {
                metricPill(
                    label: controller.sensorSource.title,
                    value: "\(Int(currentTemp.rounded()))°C",
                    isHot: ThermalPalette.band(forTemperatureC: currentTemp) == .hot
                )
            }
        }
    }

    private func metricPill(label: String, value: String, isHot: Bool) -> some View {
        HStack(spacing: 6) {
            if isHot {
                Circle()
                    .fill(ThermalPalette.hotIndicator)
                    .frame(width: 5, height: 5)
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(label)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(HUDStyle.elevatedSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(HUDStyle.hairline, lineWidth: 0.5)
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
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(actual.rounded()))")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text("RPM")
                            .font(.system(size: 10, weight: .medium))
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
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(Int(target.rounded())) RPM (\(Int(controller.computedSpeedPercent.rounded()))%)")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                    }
                }
            }

            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(HUDStyle.track)
                        .frame(height: 6)

                    Capsule()
                        .fill(HUDStyle.accent.opacity(0.85))
                        .frame(width: max(6, width * actualFraction), height: 6)
                        .animation(.easeOut(duration: 0.35), value: actual)

                    if controller.mode != .automatic && target > 0 {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.primary.opacity(0.85))
                            .frame(width: 2.5, height: 12)
                            .offset(x: min(max(width * targetFraction - 1.25, 0), max(0, width - 2.5)))
                            .animation(.easeInOut(duration: 0.25), value: target)
                    }
                }
                .frame(height: 12)
            }
            .frame(height: 12)

            HStack {
                Text("\(Int(fan.minimumRPM.rounded())) RPM")
                Spacer()
                Text("\(actualPercent)% of max")
                Spacer()
                Text("\(Int(fan.maximumRPM.rounded())) RPM")
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.tertiary)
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
                .foregroundStyle(.secondary)
            Text("Grant helper access once to apply direct SMC fan speeds.")
                .font(.system(size: 11, weight: .medium))
            Spacer()
            hudChipButton(title: "Authorize", isActive: true) {
                controller.authorizeAndApply()
            }
            .frame(width: 76)
        }
        .hudCard(padding: 9)
    }

    private func hudChipButton(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? .primary : .secondary)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isActive ? HUDStyle.activeFill : HUDStyle.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isActive ? HUDStyle.activeBorder : HUDStyle.hairline, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func hudMenuPicker<Option: Hashable>(
        title: String,
        selection: Option,
        options: [Option],
        optionTitle: @escaping (Option) -> String,
        onSelect: @escaping (Option) -> Void
    ) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    onSelect(option)
                } label: {
                    if option == selection {
                        Label(optionTitle(option), systemImage: "checkmark")
                    } else {
                        Text(optionTitle(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(optionTitle(selection))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(HUDStyle.elevatedSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(HUDStyle.hairline, lineWidth: 0.5)
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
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
                        .foregroundStyle(.primary)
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
                        .foregroundStyle(.primary)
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
        let isHot = ThermalPalette.band(forTemperatureC: temperatureC) == .hot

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
                    if isHot {
                        Circle()
                            .fill(ThermalPalette.hotIndicator)
                            .frame(width: 5, height: 5)
                    } else if isSelected {
                        Circle()
                            .fill(HUDStyle.accent)
                            .frame(width: 5, height: 5)
                    }
                }

                Text("\(Int(temperatureC.rounded()))°C")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .monospacedDigit()

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(HUDStyle.track)
                        Capsule()
                            .fill(isSelected ? HUDStyle.accent.opacity(0.85) : Color.secondary.opacity(0.45))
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
                    .fill(isSelected ? HUDStyle.activeFill : HUDStyle.elevatedSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? HUDStyle.activeBorder : HUDStyle.hairline, lineWidth: 0.5)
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

                hudChipButton(title: "Apply", isActive: true) {
                    commitManualText()
                }
                .frame(width: 58)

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

    private func manualPresetButton(preset: FixedSpeedPreset, fan: FanReading) -> some View {
        let presetRPM = FanCurve.rpm(
            forPercent: preset.percent,
            minimumRPM: fan.minimumRPM,
            maximumRPM: fan.maximumRPM
        )
        let isActive = abs(controller.manualRPM - presetRPM) <= 50.0

        return hudChipButton(title: preset.title, isActive: isActive) {
            controller.setManualPercent(preset.percent)
            controller.commitManualRPMFromUI()
        }
    }

    private var curveModeSection: some View {
        let fan = controller.snapshot.primaryFan
        let activePreset = CurvePreset.matching(controller.curve)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                hudMenuPicker(
                    title: "Sensor",
                    selection: controller.sensorSource,
                    options: TemperatureSensorSource.allCases,
                    optionTitle: \.title,
                    onSelect: { newSource in
                        DispatchQueue.main.async {
                            controller.sensorSource = newSource
                        }
                    }
                )
                .frame(maxWidth: .infinity)

                hudMenuPicker(
                    title: "Smoothing",
                    selection: controller.smoothingPreset,
                    options: FanSmoothingPreset.allCases,
                    optionTitle: \.title,
                    onSelect: { newPreset in
                        DispatchQueue.main.async {
                            controller.smoothingPreset = newPreset
                        }
                    }
                )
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

    private func curvePresetButton(preset: CurvePreset, isActive: Bool) -> some View {
        hudChipButton(title: preset.title, isActive: isActive) {
            controller.applyPreset(preset)
            selectedPointID = controller.curve.points.first?.id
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
        HStack(spacing: 8) {
            Button {
                navigation.showsSettings = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Open FanSpeed settings")

            Spacer(minLength: 8)

            Button {
                controller.refresh()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11))
        .controlSize(.small)
        .hudCard(padding: 8)
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    navigation.showsSettings = false
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .controlSize(.small)

                Text("Settings")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)

                Spacer()
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Toggle(
                        controller.hasFans ? "Show Menu Bar Readings" : "Show Temp in Menu Bar",
                        isOn: $controller.showMenuBarText
                    )
                    .toggleStyle(HUDCheckboxStyle())
                    .font(.system(size: 11))

                    Spacer(minLength: 4)

                    if controller.hasFans && controller.showMenuBarText {
                        Picker("Menu Bar Display", selection: Binding(
                            get: { controller.displayStyle },
                            set: { style in
                                DispatchQueue.main.async {
                                    controller.displayStyle = style
                                }
                            }
                        )) {
                            ForEach(MenuBarDisplayStyle.allCases) { style in
                                Text(style.title).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.mini)
                        .frame(width: 132)
                    }
                }

                if controller.hasFans && controller.showMenuBarText &&
                    controller.displayStyle != .fanSpeedOnly && controller.mode == .manual {
                    HStack {
                        Text("Menu Bar Sensor")
                            .font(.system(size: 11))
                        Spacer()
                        hudMenuPicker(
                            title: "Menu Bar Sensor",
                            selection: controller.sensorSource,
                            options: TemperatureSensorSource.allCases,
                            optionTitle: \.title,
                            onSelect: { source in
                                DispatchQueue.main.async {
                                    controller.sensorSource = source
                                }
                            }
                        )
                        .frame(width: 92)
                    }
                }

                backgroundOpacitySetting
            }
            .hudCard(padding: 8)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Launch at Login", isOn: Binding(
                    get: { launchAtLoginEnabled },
                    set: updateLaunchAtLogin
                ))
                .toggleStyle(HUDCheckboxStyle())

                if controller.hasFans {
                    Toggle("Restore on Quit", isOn: $controller.restoreAutomaticOnQuit)
                        .toggleStyle(HUDCheckboxStyle())
                }
            }
            .font(.system(size: 11))
            .frame(maxWidth: .infinity, alignment: .leading)
            .hudCard(padding: 8)
        }
        .onAppear {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        }
    }

    private var backgroundOpacitySetting: some View {
        HStack(spacing: 8) {
            Slider(
                value: Binding(
                    get: { effectiveBackgroundOpacity },
                    set: { backgroundOpacity = $0 }
                ),
                in: 0...1,
                step: 0.05
            ) {
                Text("Background Opacity")
                    .font(.system(size: 11))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .controlSize(.small)
            .tint(HUDStyle.accent)
            .disabled(reduceTransparency)
            .help(
                reduceTransparency
                    ? "Reduce Transparency in macOS keeps the background solid"
                    : "Set the background to 100% for easier reading"
            )

            Text(effectiveBackgroundOpacity, format: .percent.precision(.fractionLength(0)))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .frame(minWidth: 34, alignment: .trailing)
                .accessibilityHidden(true)
        }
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
                with: .color(Color.primary.opacity(0.24)),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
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

        context.fill(
            areaPath,
            with: .linearGradient(
                Gradient(colors: [
                    HUDStyle.accent.opacity(0.22),
                    HUDStyle.accent.opacity(0.03)
                ]),
                startPoint: CGPoint(x: plot.midX, y: plot.minY),
                endPoint: CGPoint(x: plot.midX, y: plot.maxY)
            )
        )
        context.stroke(
            linePath,
            with: .color(HUDStyle.accent.opacity(0.95)),
            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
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
            with: .color(Color.primary.opacity(0.28)),
            style: StrokeStyle(lineWidth: 1.0, dash: [4, 3])
        )

        let outerHalo = CGRect(x: markerPos.x - 8, y: markerPos.y - 8, width: 16, height: 16)
        context.fill(Path(ellipseIn: outerHalo), with: .color(markerColor.opacity(0.18)))

        let dotRect = CGRect(x: markerPos.x - 4, y: markerPos.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: dotRect), with: .color(markerColor))
        context.stroke(Path(ellipseIn: dotRect), with: .color(.white), lineWidth: 1.4)
    }

    private func drawControlNodes(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        for point in curve.points {
            let pos = geometry.position(for: point)
            let isSelected = (point.id == selectedPointID)
            let radius: CGFloat = isSelected ? 5.6 : 4.4
            let nodeRect = CGRect(x: pos.x - radius, y: pos.y - radius, width: radius * 2, height: radius * 2)

            if isSelected {
                let haloRect = nodeRect.insetBy(dx: -3.0, dy: -3.0)
                context.fill(Path(ellipseIn: haloRect), with: .color(HUDStyle.accent.opacity(0.24)))
                context.fill(Path(ellipseIn: nodeRect), with: .color(HUDStyle.accent))
                context.stroke(Path(ellipseIn: nodeRect), with: .color(.white), lineWidth: 1.6)
            } else {
                context.fill(Path(ellipseIn: nodeRect), with: .color(.white.opacity(0.92)))
                context.stroke(Path(ellipseIn: nodeRect), with: .color(Color.primary.opacity(0.45)), lineWidth: 1.3)
            }
        }
    }
}

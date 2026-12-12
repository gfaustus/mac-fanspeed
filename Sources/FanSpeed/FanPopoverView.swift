import AppKit
import ServiceManagement
import SwiftUI

public struct FanPopoverView: View {
    @ObservedObject var controller: FanController
    @State private var manualInputText: String = ""
    @State private var selectedPointID: UUID?
    @State private var launchAtLoginEnabled: Bool = (SMAppService.mainApp.status == .enabled)

    public init(controller: FanController) {
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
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

            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 380)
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

    private var headerSection: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: controller.mode == .automatic ? "fanblades" : "fanblades.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("FanSpeed")
                        .font(.system(size: 15, weight: .bold))
                }
                Text(controller.statusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 8) {
                metricPill(
                    label: controller.sensorSource.title,
                    value: "\(Int(controller.currentSensorTemperatureC.rounded()))°C"
                )
                metricPill(
                    label: "Actual",
                    value: "\(Int(controller.snapshot.primaryFan.actualRPM.rounded())) RPM"
                )
            }
        }
    }

    private func metricPill(label: String, value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var modePickerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(
                "Mode",
                selection: Binding(
                    get: { controller.mode },
                    set: { newMode in
                        DispatchQueue.main.async {
                            controller.userSelectedMode(newMode)
                        }
                    }
                )
            ) {
                ForEach(FanControlMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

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
        .padding(8)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var automaticModeSection: some View {
        let fan = controller.snapshot.primaryFan
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                sensorCard(title: "CPU Peak", value: "\(Int(controller.snapshot.cpuPeakC.rounded()))°C")
                sensorCard(title: "CPU Average", value: "\(Int(controller.snapshot.cpuAverageC.rounded()))°C")
                sensorCard(title: "GPU Peak", value: "\(Int(controller.snapshot.gpuPeakC.rounded()))°C")
                sensorCard(title: "System Warmest", value: "\(Int(controller.snapshot.systemWarmestC.rounded()))°C")
            }

            HStack {
                Text("Hardware Fan Range")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(fan.minimumRPM.rounded())) to \(Int(fan.maximumRPM.rounded())) RPM")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)
        }
    }

    private func sensorCard(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 7))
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
                    .frame(width: 90)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .onSubmit {
                        commitManualText()
                    }

                Button("Apply") {
                    commitManualText()
                }
                .controlSize(.small)

                Spacer()

                Text("\(percent)% of max")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            VStack(spacing: 4) {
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

                HStack {
                    Text("\(Int(fan.minimumRPM.rounded())) RPM")
                    Spacer()
                    Text("\(Int(controller.manualRPM.rounded())) RPM")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Text("\(Int(fan.maximumRPM.rounded())) RPM")
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }

            HStack(spacing: 6) {
                ForEach([0, 25, 50, 75, 100], id: \.self) { presetPercent in
                    Button(presetPercent == 0 ? "Min" : (presetPercent == 100 ? "Max" : "\(presetPercent)%")) {
                        controller.setManualPercent(Double(presetPercent))
                        controller.commitManualRPMFromUI()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var curveModeSection: some View {
        let fan = controller.snapshot.primaryFan
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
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
                .frame(width: 118)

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
                .frame(width: 102)

                Spacer(minLength: 4)

                Text("Target \(Int(controller.activeTargetRPM.rounded())) RPM (\(Int(controller.computedSpeedPercent.rounded()))%)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            CurveGraphCanvas(
                curve: controller.curve,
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
            .frame(height: 175)

            selectedPointControls(fan: fan)

            HStack(spacing: 6) {
                Text("Presets")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                ForEach(CurvePreset.allCases, id: \.self) { preset in
                    Button(preset.title) {
                        controller.applyPreset(preset)
                        selectedPointID = controller.curve.points.first?.id
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
    }

    private func selectedPointControls(fan: FanReading) -> some View {
        let activePoint = controller.curve.points.first(where: { $0.id == selectedPointID }) ?? controller.curve.points.first
        return VStack(alignment: .leading, spacing: 6) {
            if let point = activePoint {
                let pointRPM = Int(FanCurve.rpm(
                    forPercent: point.speedPercent,
                    minimumRPM: fan.minimumRPM,
                    maximumRPM: fan.maximumRPM
                ).rounded())

                HStack(spacing: 8) {
                    Text("Node: \(Int(point.temperatureC.rounded()))°C at \(Int(point.speedPercent.rounded()))% (\(pointRPM) RPM)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()

                    Spacer()

                    Stepper(
                        "Temp",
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

                    Stepper(
                        "Speed",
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

                    Button("Add Node") {
                        if let created = controller.addCurvePoint(
                            temperatureC: min(95, point.temperatureC + 8),
                            speedPercent: min(100, point.speedPercent + 15)
                        ) {
                            selectedPointID = created.id
                        }
                    }
                    .controlSize(.mini)
                    .disabled(controller.curve.points.count >= FanCurve.maximumPointCount)

                    Button("Remove") {
                        controller.removeCurvePoint(id: point.id)
                        selectedPointID = controller.curve.points.first?.id
                    }
                    .controlSize(.mini)
                    .disabled(controller.curve.points.count <= FanCurve.minimumPointCount)
                }
            }
        }
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Toggle("Show RPM in Menu Bar", isOn: $controller.showMenuBarText)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Spacer()

                Toggle("Restore Auto on Quit", isOn: $controller.restoreAutomaticOnQuit)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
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

                Spacer()

                Button("Refresh") {
                    controller.refresh()
                }
                .controlSize(.small)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .controlSize(.small)
            }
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
    public let currentTemperatureC: Double
    public let currentSpeedPercent: Double
    @Binding public var selectedPointID: UUID?
    public var onPointMoved: (UUID, Double, Double) -> Void
    public var onPointAdded: (Double, Double) -> Void

    @State private var draggingPointID: UUID?

    public init(
        curve: FanCurve,
        currentTemperatureC: Double,
        currentSpeedPercent: Double,
        selectedPointID: Binding<UUID?>,
        onPointMoved: @escaping (UUID, Double, Double) -> Void,
        onPointAdded: @escaping (Double, Double) -> Void
    ) {
        self.curve = curve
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
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.05))

                Canvas { context, size in
                    let geo = CurveGraphGeometry(canvasSize: size)
                    drawGrid(context: &context, geometry: geo)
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
                Gradient(colors: [Color.accentColor.opacity(0.28), Color.accentColor.opacity(0.03)]),
                startPoint: CGPoint(x: plot.midX, y: plot.minY),
                endPoint: CGPoint(x: plot.midX, y: plot.maxY)
            )
        )
        context.stroke(linePath, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
    }

    private func drawCurrentOperatingMarker(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        let plot = geometry.plotRect
        let markerPos = geometry.position(forTemperatureC: currentTemperatureC, speedPercent: currentSpeedPercent)

        var vLine = Path()
        vLine.move(to: CGPoint(x: markerPos.x, y: plot.minY))
        vLine.addLine(to: CGPoint(x: markerPos.x, y: plot.maxY))
        context.stroke(
            vLine,
            with: .color(.orange.opacity(0.65)),
            style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
        )

        let haloRect = CGRect(x: markerPos.x - 6, y: markerPos.y - 6, width: 12, height: 12)
        context.fill(Path(ellipseIn: haloRect), with: .color(.orange.opacity(0.28)))

        let dotRect = CGRect(x: markerPos.x - 3.5, y: markerPos.y - 3.5, width: 7, height: 7)
        context.fill(Path(ellipseIn: dotRect), with: .color(.orange))
    }

    private func drawControlNodes(context: inout GraphicsContext, geometry: CurveGraphGeometry) {
        for point in curve.points {
            let pos = geometry.position(for: point)
            let isSelected = (point.id == selectedPointID)
            let radius: CGFloat = isSelected ? 6.5 : 5.0
            let nodeRect = CGRect(x: pos.x - radius, y: pos.y - radius, width: radius * 2, height: radius * 2)

            context.fill(Path(ellipseIn: nodeRect), with: .color(.white))
            context.stroke(
                Path(ellipseIn: nodeRect),
                with: .color(isSelected ? .orange : .accentColor),
                lineWidth: isSelected ? 2.5 : 2.0
            )
        }
    }
}

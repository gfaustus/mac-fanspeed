import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    public let controller = FanController()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let popoverNavigation = FanPopoverNavigation()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        LaunchAtLoginDefault.applyIfNeeded()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.toolTip = "FanSpeed"
        }

        popover.contentSize = NSSize(width: 380, height: 360)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: FanPopoverView(
            controller: controller, reduceTransparencyOverride: nil, navigation: popoverNavigation
        ))

        controller.onStatusBarChange = { [weak self] in
            self?.updateStatusButton()
        }

        updateStatusButton()
        controller.startMonitoring()

        if controller.hasFans && !controller.isHelperInstalled &&
            (controller.mode != .automatic || FileManager.default.fileExists(atPath: SMCClient.legacyHelperPath)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.controller.authorizeAndApply()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        controller.shutDown()
    }

    public func popoverDidClose(_ notification: Notification) {
        popoverNavigation.showsSettings = false
    }

    public func updateStatusButton() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        if !controller.hasFans || controller.effectiveDisplayStyle == .temperatureOnly {
            symbol = "thermometer.medium"
        } else {
            symbol = controller.mode == .automatic ? "fanblades" : "fanblades.fill"
        }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "FanSpeed")
        button.image?.isTemplate = true
        button.title = controller.showMenuBarText ? " \(controller.menuBarLabel)" : ""
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            controller.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    public static func renderSnapshotPNG(
        controller: FanController,
        to outputURL: URL,
        defaults: UserDefaults = .standard,
        backdrop: Color = .black,
        colorScheme: ColorScheme = .dark,
        reduceTransparency: Bool? = nil,
        showsSettings: Bool = false
    ) throws -> CGSize {
        let navigation = FanPopoverNavigation()
        navigation.showsSettings = showsSettings
        let view = FanPopoverView(
            controller: controller, reduceTransparencyOverride: reduceTransparency, navigation: navigation
        )
            .defaultAppStorage(defaults)
            .background(backdrop)
            .environment(\.colorScheme, colorScheme)
        let hostingView = NSHostingView(rootView: view)
        hostingView.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        let fitting = hostingView.fittingSize
        let size = NSSize(width: max(380, fitting.width), height: max(260, fitting.height))
        hostingView.frame = NSRect(origin: .zero, size: size)
        hostingView.layoutSubtreeIfNeeded()

        guard let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
            throw CocoaError(.coderInvalidValue)
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.coderInvalidValue)
        }
        try pngData.write(to: outputURL)
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
}

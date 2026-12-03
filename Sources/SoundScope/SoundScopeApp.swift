import AppKit
import SoundScopeDSP
import SwiftUI

final class FloatingScopePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var panel: FloatingScopePanel!
    private var statusItem: NSStatusItem?
    private let audioEngine = AudioEngine()
    private let uiState = ScopeUIState()
    private lazy var analyzer = AudioAnalyzer(palette: uiState.theme.palette)
    private var expandedHeight: CGFloat = 220

    private let frameKey = "SoundScope.windowFrame"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultFrame = NSRect(
            x: screenFrame.minX + 16,
            y: screenFrame.minY + 12,
            width: screenFrame.width - 32,
            height: 220
        )

        let initialFrame: NSRect
        if let saved = UserDefaults.standard.string(forKey: frameKey) {
            let parsed = NSRectFromString(saved)
            initialFrame = (parsed.width >= 320 && parsed.height >= 120) ? parsed : defaultFrame
        } else {
            initialFrame = defaultFrame
        }
        expandedHeight = max(160, initialFrame.height)

        panel = FloatingScopePanel(
            contentRect: initialFrame,
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.delegate = self
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isFloatingPanel = uiState.alwaysOnTop
        panel.level = uiState.alwaysOnTop ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.065, blue: 0.08, alpha: 0.96)
        panel.minSize = NSSize(width: 320, height: 34)

        let rootView = ScopeBarView(
            audioEngine: audioEngine,
            analyzer: analyzer,
            onDock: { [weak self] edge in self?.dock(edge) },
            onToggleAlwaysOnTop: { [weak self] pinned in self?.setAlwaysOnTop(pinned) },
            onToggleCollapse: { [weak self] collapsed in self?.setCollapsed(collapsed) },
            onHide: { [weak self] in self?.panel.orderOut(nil) },
            onQuit: { NSApp.terminate(nil) },
            uiState: uiState
        )
        panel.contentView = NSHostingView(rootView: rootView)
        panel.orderFrontRegardless()

        setupStatusBarItem()
        audioEngine.start(source: .systemAudio)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveFrame()
        audioEngine.stop()
    }

    func windowDidMove(_ notification: Notification) {
        saveFrame()
    }

    func windowDidResize(_ notification: Notification) {
        if !uiState.isCollapsed {
            expandedHeight = max(140, panel.frame.height)
            saveFrame()
        }
    }

    // MARK: - Menu Bar Icon

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "SoundScope")
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Show / Hide SoundScope", action: #selector(toggleVisibility), keyEquivalent: "")
        menu.addItem(.separator())

        let topItem = NSMenuItem(title: "Always on Top", action: #selector(menuToggleAlwaysOnTop(_:)), keyEquivalent: "")
        topItem.state = uiState.alwaysOnTop ? .on : .off
        menu.addItem(topItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Dock Bottom", action: #selector(menuDockBottom), keyEquivalent: "")
        menu.addItem(withTitle: "Dock Top", action: #selector(menuDockTop), keyEquivalent: "")
        menu.addItem(withTitle: "Dock Left", action: #selector(menuDockLeft), keyEquivalent: "")
        menu.addItem(withTitle: "Dock Right", action: #selector(menuDockRight), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit SoundScope", action: #selector(menuQuit), keyEquivalent: "q")

        for menuItem in menu.items {
            menuItem.target = self
        }
        item.menu = menu
        self.statusItem = item
    }

    @objc private func toggleVisibility() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            showPanel()
        }
    }

    @objc private func menuToggleAlwaysOnTop(_ sender: NSMenuItem) {
        uiState.alwaysOnTop.toggle()
        setAlwaysOnTop(uiState.alwaysOnTop)
        sender.state = uiState.alwaysOnTop ? .on : .off
    }

    @objc private func menuDockBottom() { showPanel(); dock(.bottom) }
    @objc private func menuDockTop() { showPanel(); dock(.top) }
    @objc private func menuDockLeft() { showPanel(); dock(.left) }
    @objc private func menuDockRight() { showPanel(); dock(.right) }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - Window Actions

    private func showPanel() {
        panel.orderFrontRegardless()
    }

    private func setAlwaysOnTop(_ pinned: Bool) {
        panel.isFloatingPanel = pinned
        panel.level = pinned ? .floating : .normal
    }

    private func setCollapsed(_ collapsed: Bool) {
        var frame = panel.frame
        if collapsed {
            expandedHeight = max(150, frame.height)
            let newH: CGFloat = 34
            // Keep top or bottom edge anchored depending on which half of screen it sits on
            if let screen = panel.screen ?? NSScreen.main, frame.midY > screen.visibleFrame.midY {
                frame.origin.y += (frame.height - newH)
            }
            frame.size.height = newH
        } else {
            let newH = max(160, expandedHeight)
            if let screen = panel.screen ?? NSScreen.main, frame.midY > screen.visibleFrame.midY {
                frame.origin.y -= (newH - frame.height)
            }
            frame.size.height = newH
        }
        panel.setFrame(frame, display: true, animate: true)
    }

    private func dock(_ edge: DockEdge) {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        if uiState.isCollapsed {
            uiState.isCollapsed = false
        }
        let vis = screen.visibleFrame
        let target: NSRect
        switch edge {
        case .bottom:
            let h = min(max(expandedHeight, 180), 340)
            target = NSRect(x: vis.minX + 12, y: vis.minY + 8, width: vis.width - 24, height: h)
        case .top:
            let h = min(max(expandedHeight, 180), 340)
            target = NSRect(x: vis.minX + 12, y: vis.maxY - h - 8, width: vis.width - 24, height: h)
        case .left:
            let w: CGFloat = 360
            target = NSRect(x: vis.minX + 8, y: vis.minY + 12, width: w, height: vis.height - 24)
        case .right:
            let w: CGFloat = 360
            target = NSRect(x: vis.maxX - w - 8, y: vis.minY + 12, width: w, height: vis.height - 24)
        }
        panel.setFrame(target, display: true, animate: true)
        saveFrame()
    }

    private func saveFrame() {
        guard !uiState.isCollapsed else { return }
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: frameKey)
    }
}

@main
struct SoundScopeMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

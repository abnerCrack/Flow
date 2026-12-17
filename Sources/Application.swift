import SwiftUI
import UniformTypeIdentifiers

final class DropContainer: NSView {
    let model:FlowModel
    init(_ model:FlowModel) {
        self.model = model
        super.init(frame:NSRect(x:0,y:0,width:950,height:636))
        let host = NSHostingView(rootView:Dashboard(model:model))
        host.frame = bounds
        host.autoresizingMask = [.width,.height]
        host.sizingOptions = []
        addSubview(host)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder:NSCoder) { fatalError("Programmatic view") }

    func urls(in board:NSPasteboard) -> [URL] {
        let files = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        return files.filter { $0.isFileURL && $0.pathExtension.lowercased() == "app" }
    }
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation {
        model.dragging = !urls(in:sender.draggingPasteboard).isEmpty
        return model.dragging ? .copy : []
    }
    override func draggingUpdated(_ sender:NSDraggingInfo) -> NSDragOperation { model.dragging ? .copy : [] }
    override func draggingExited(_ sender:NSDraggingInfo?) { model.dragging = false }
    override func draggingEnded(_ sender:NSDraggingInfo) { model.dragging = false }
    override func prepareForDragOperation(_ sender:NSDraggingInfo) -> Bool { model.dragging }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        model.dragging = false
        let files = urls(in:sender.draggingPasteboard)
        guard !files.isEmpty else { return false }
        model.add(files)
        return true
    }
}

@main
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static let shared = AppDelegate()
    static func main() {
        signal(SIGPIPE,SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = shared
        app.run()
    }
    lazy var model = FlowModel()
    var window:NSWindow!
    var status:NSStatusItem!
    let panel = NSPopover()

    func applicationDidFinishLaunching(_ notification:Notification) {
        setMenus()
        let content = DropContainer(model)
        window = NSWindow(contentRect:content.frame,styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                          backing:.buffered,defer:false)
        window.title = "流向"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width:824,height:585)
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("Main")
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.fullScreenPrimary]
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        if let button = status.button {
            button.image = Bolt.menuImage()
            button.target = self
            button.action = #selector(togglePanel)
            button.toolTip = "流向 · 管理应用代理"
        }
        let controller = NSHostingController(rootView:QuickPanel(model:model))
        controller.sizingOptions = [.preferredContentSize]
        panel.contentViewController = controller
        panel.behavior = .transient
        show(nil)
    }

    func application(_ application:NSApplication,open urls:[URL]) {
        model.add(urls.filter(\.isFileURL))
        show(nil)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        show(nil)
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        model.shutdown { DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate:true) } }
        return .terminateLater
    }
    func show(_ id:String?) {
        guard let window else { return }
        panel.performClose(nil)
        if let id { model.selection = id }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }

    @objc func togglePanel() {
        if panel.isShown { panel.performClose(nil) }
        else if let button = status.button {
            panel.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
            panel.contentViewController?.view.window?.makeKey()
        }
    }

    @objc func pick() { show(nil); model.pick() }
    @objc func settings() { show(nil); model.settings = true }
    @objc func showWindow() { show(nil) }
    @objc func about() { NSApp.orderFrontStandardAboutPanel(nil) }

    private func setMenus() {
        let root = NSMenu()
        func menu(_ label:String) -> NSMenu {
            let item = root.addItem(withTitle:label,action:nil,keyEquivalent:"")
            let menu = NSMenu(title:label)
            item.submenu = menu
            return menu
        }
        let main = menu("流向")
        main.addItem(withTitle:"关于流向",action:#selector(about),keyEquivalent:"").target = self
        main.addItem(.separator())
        main.addItem(withTitle:"设置…",action:#selector(settings),keyEquivalent:",").target = self
        main.addItem(.separator())
        main.addItem(withTitle:"隐藏流向",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        main.addItem(withTitle:"退出流向",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = menu("文件")
        file.addItem(withTitle:"添加应用…",action:#selector(pick),keyEquivalent:"o").target = self
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = menu("编辑")
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let windows = menu("窗口")
        windows.addItem(withTitle:"显示主窗口",action:#selector(showWindow),keyEquivalent:"1").target = self
        windows.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = root
    }
}

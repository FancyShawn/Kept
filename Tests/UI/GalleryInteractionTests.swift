import SwiftUI
import AppKit

// Run separately from test.sh. This hosts the real gallery in an isolated
// offscreen window, without access to the user's workspace or preferences.
@main @MainActor struct GalleryInteractionTests {
    static func main() async throws {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named:.darkAqua)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "Kept-GalleryTests-"+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer {
            try? FileManager.default.removeItem(at:root)
            prefs.removePersistentDomain(forName:suite)
        }
        let m = try Model(Storage(root:root),sample:true,defaults:prefs)
        let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:1290,height:825),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        let host = NSHostingView(rootView:RootView(m:m).defaultAppStorage(prefs))
        host.sizingOptions = []
        window.isMovableByWindowBackground = true
        window.contentView = host
        window.orderBack(nil)
        func settle() async throws {
            try await Task.sleep(for:.milliseconds(230))
            host.layoutSubtreeIfNeeded()
        }
        func find(_ parent:NSView) -> MarqueeView? {
            if let view = parent as? MarqueeView { return view }
            return parent.subviews.compactMap { find($0) }.first
        }
        func capture(_ key:String) throws {
            guard CommandLine.arguments.contains("--snapshots") else { return }
            let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/qa-grid-"+key+".png"))
        }
        func send(_ type:NSEvent.EventType,_ point:CGPoint,_ flags:NSEvent.ModifierFlags = []) {
            let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1)!
            window.sendEvent(event)
        }
        try await settle()
        let surface = find(host)!
        let items = m.visible
        let first = surface.cells[items[0].id]!, second = surface.cells[items[1].id]!
        let start = surface.convert(CGPoint(x:first.minX-6,y:first.minY-5),to:nil)
        let end = surface.convert(CGPoint(x:second.midX,y:second.midY),to:nil)
        let later = surface.cells[items[6].id]!
        let nextDay = surface.convert(CGPoint(x:surface.cells[items[2].id]!.midX,y:later.minY+6),to:nil)
        try capture("default")
        precondition(host.hitTest(host.convert(start,from:nil)) === surface,"blank area must accept a marquee")
        precondition(host.hitTest(host.convert(end,from:nil)) !== surface,"tile must keep its drag and click handlers")
        send(.leftMouseDown,start)
        send(.leftMouseDragged,nextDay)
        send(.leftMouseUp,nextDay)
        try await settle()
        precondition(surface.batch == Set(items.prefix(9).map(\.id)),"cross date headers")
        send(.leftMouseDown,start)
        send(.leftMouseDragged,end)
        try await settle()
        try capture("drag")
        send(.leftMouseUp,end)
        try await settle()
        let pair = Set(items.prefix(2).map(\.id))
        precondition(surface.batch == pair,"expected first two items")
        let third = surface.cells[items[2].id]!
        let right = surface.convert(CGPoint(x:third.maxX+4,y:third.maxY+2),to:nil)
        let mid = surface.convert(CGPoint(x:third.midX,y:third.midY),to:nil)
        send(.leftMouseDown,right,.shift)
        send(.leftMouseDragged,mid,.shift)
        send(.leftMouseUp,mid,.shift)
        try await settle()
        precondition(surface.batch == pair.union([items[2].id]),"reverse and additive selection")
        send(.leftMouseDown,right,.command)
        send(.leftMouseDragged,mid,.command)
        send(.leftMouseUp,mid,.command)
        try await settle()
        precondition(surface.batch == pair,"toggle a subset")
        func shortcut(_ key:String,_ code:UInt16) -> Bool {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code)!
            return host.performKeyEquivalent(with:event)
        }
        precondition(shortcut("-",27),"zoom out shortcut")
        try await settle()
        precondition(surface.cells[items[0].id]!.width < first.width)
        precondition(shortcut("=",24),"zoom in shortcut")
        try await settle()
        precondition(surface.cells[items[0].id]!.width == first.width)
        precondition(shortcut("0",29),"reset shortcut")
        try await settle()
        precondition(prefs.integer(forKey:"galleryColumns") == 0)
        prefs.set(8,forKey:"galleryColumns")
        try await settle()
        precondition(surface.cells[items[0].id]!.width < first.width && surface.batch == pair)
        try capture("dense")
        prefs.set(2,forKey:"galleryColumns")
        try await settle()
        precondition(surface.cells[items[0].id]!.width > first.width && surface.batch == pair)
        try capture("large")
        window.setContentSize(NSSize(width:1050,height:660))
        try await settle()
        try capture("narrow")
        let edge = surface.convert(CGPoint(x:surface.visibleRect.maxX-20,y:surface.visibleRect.maxY+28),to:nil)
        let top = surface.convert(CGPoint(x:6,y:surface.visibleRect.minY+15),to:nil)
        send(.leftMouseDown,top)
        send(.leftMouseDragged,edge)
        try await settle()
        try await settle()
        send(.leftMouseUp,edge)
        try await settle()
        print("Scrolled",surface.visibleRect.minY,"selected",surface.batch.count)
        precondition(surface.visibleRect.minY > 0 && surface.batch.contains(items[0].id),"scroll and keep previous rows")
        m.search = "nothing matches this"
        try await settle()
        m.search = ""
        m.grid = false
        try await settle()
        let list = find(host)!
        precondition(list.batch.isEmpty)
        let one = list.cells[items[0].id]!, two = list.cells[items[1].id]!
        let a = list.convert(CGPoint(x:one.minX-5,y:one.midY),to:nil)
        let b = list.convert(CGPoint(x:two.midX,y:two.midY),to:nil)
        send(.leftMouseDown,a)
        send(.leftMouseDragged,b)
        send(.leftMouseUp,b)
        try await settle()
        precondition(list.batch == pair)
        send(.leftMouseDown,a)
        send(.leftMouseUp,a)
        try await settle()
        precondition(list.batch.isEmpty)
        window.orderOut(nil)
        print("PASS · grid and list marquee, reverse, additive, toggle, dense and large zoom, filter reset")
    }
}

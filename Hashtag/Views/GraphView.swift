import SwiftUI

/// A window per folder showing how its files link to each other.
final class GraphWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [ObjectIdentifier: GraphWindowController] = [:]
    private let key: ObjectIdentifier
    /// Zooming and panning asked for from outside the view: the View menu's keys and scrolling.
    let commands = GraphCommands()
    private var scrollMonitor: Any?

    /// The graph window, when it is the one the keyboard is in: itself, or something hanging
    /// from it (its "?" popover is a window of its own).
    static var key: GraphWindowController? {
        var window = NSApp.keyWindow
        while let current = window {
            if let graph = current.windowController as? GraphWindowController { return graph }
            window = current.parent
        }
        return nil
    }

    // The View menu names its zoom items for what they will act on.
    func windowDidBecomeKey(_ notification: Notification) { AppController.shared.graphInFront = true }
    func windowDidResignKey(_ notification: Notification) {
        // (A moment later: which window has the keyboard next isn't settled yet.)
        DispatchQueue.main.async { AppController.shared.graphInFront = Self.key != nil }
    }

    static func show(for workspace: Workspace) {
        let key = ObjectIdentifier(workspace)
        let controller = open[key] ?? GraphWindowController(workspace: workspace, key: key)
        open[key] = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private init(workspace: Workspace, key: ObjectIdentifier) {
        self.key = key
        let host = NSHostingController(rootView: GraphView(workspace: workspace, commands: commands).environment(AppSettings.shared))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
        window.title = "Graph"
        window.subtitle = workspace.root?.lastPathComponent ?? ""
        window.setContentSize(NSSize(width: 760, height: 560))
        window.minSize = NSSize(width: 360, height: 280)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("HashtagGraph")
        super.init(window: window)
        window.delegate = self
        if let parent = workspace.window, !window.setFrameUsingName("HashtagGraph") {
            window.setFrameOrigin(NSPoint(x: parent.frame.midX - 380, y: parent.frame.midY - 280))
        }
        // SwiftUI has no scrolling for a plain drawing, so scroll events over this window are
        // read here: two fingers (or a Magic Mouse) pan, a wheel or ⌘-scroll zooms.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  window.contentView?.frame.contains(event.locationInWindow) == true else { return event }
            if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
                // A wheel reports lines, a trackpad points.
                let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : max(-5, min(5, event.scrollingDeltaY)) * 0.08
                if amount != 0 { self.commands.send(.zoom(exp(amount))) }
            } else if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
                self.commands.send(.pan(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)))
            }
            return nil
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        Self.open[key] = nil
        AppController.shared.graphInFront = false
    }

    /// The graph belongs to its document window and goes when that closes.
    static func close(for workspace: Workspace) {
        open[ObjectIdentifier(workspace)]?.close()
    }
}

/// Things asked of the graph from outside its view. The view takes them when `token` changes.
@Observable
final class GraphCommands {
    enum Action { case zoom(CGFloat), fit, pan(CGSize) }
    private(set) var token = 0
    @ObservationIgnored private var waiting: [Action] = []
    /// Whether a graph is on screen to take them. While there isn't one (the folder is still
    /// being read, or there is nothing to draw) they are dropped, not saved up to replay.
    @ObservationIgnored var listening = false { didSet { if !listening { waiting = [] } } }

    func send(_ action: Action) {
        guard listening else { return }
        waiting.append(action)
        token += 1
    }

    func take() -> [Action] {
        defer { waiting = [] }
        return waiting
    }
}

/// Force-directed layout. The positions aren't observed (they change every frame while it settles);
/// `settled` is, so the view stops its animation clock once nothing moves.
@Observable
final class GraphModel {
    nonisolated static let nodeLimit = 600

    struct Node {
        let url: URL
        let key: String
        var title: String
        var p: CGPoint
        var v = CGVector.zero
        var degree = 0
    }
    @ObservationIgnored private(set) var nodes: [Node] = []
    @ObservationIgnored private(set) var edges: [(Int, Int)] = []
    @ObservationIgnored private(set) var neighbours: [Set<Int>] = []
    @ObservationIgnored private var heat = 1.0
    @ObservationIgnored var dragging: Int? {
        didSet {
            if oldValue == nil, dragging != nil { heatAtGrab = heat; movedSinceGrab = false }
            updateSettled()
        }
    }
    /// How far the layout still had to go when a file was picked up (see `drop`).
    @ObservationIgnored private var heatAtGrab = 0.0
    /// Whether the file picked up has been moved yet (a press alone doesn't move it).
    @ObservationIgnored private(set) var movedSinceGrab = false
    /// Files you have dragged somewhere: they stay where they were dropped (by key, so a new
    /// layout of the same folder keeps them).
    @ObservationIgnored private(set) var pinned: Set<String> = []
    private(set) var settled = true
    /// Files in the folder, of which `nodes.count` are drawn.
    private(set) var total = 0
    private(set) var linkCount = 0
    /// Bumped when the picture changes without the layout moving (hover, drag, new data).
    private(set) var revision = 0

    private func updateSettled() {
        let now = heat < 0.004 && dragging == nil
        if now != settled { settled = now }
    }

    /// What the picture was last built from. The same files and links need no new layout; if the
    /// titles are the same too, nothing changes at all.
    @ObservationIgnored private var structure = 0
    @ObservationIgnored private var titles = 0

    /// `links` are pairs of positions in `index.files` (from `FolderIndex.edges`, worked out off the
    /// main thread). Returns false, changing nothing, when the picture would be the same.
    @discardableResult func load(_ index: FolderIndex, links: [[Int]]) -> Bool {
        let shown = index.files.prefix(Self.nodeLimit)
        var shape = Hasher(), names = Hasher()
        for file in shown { shape.combine(file.key); names.combine(file.title) }
        shape.combine(links)
        shape.combine(index.files.count + index.skipped)
        let newStructure = shape.finalize(), newTitles = names.finalize()
        if newStructure == structure, nodes.count == shown.count {
            if newTitles == titles { return false }
            // Only titles changed (someone is writing a heading): relabel, and leave the layout
            // exactly where it is instead of setting it moving again.
            for (i, file) in shown.enumerated() where nodes[i].key == file.key { nodes[i].title = file.title }
            titles = newTitles
            revision += 1
            return true
        }
        structure = newStructure
        titles = newTitles
        let previous = Dictionary(nodes.map { ($0.key, $0.p) }, uniquingKeysWith: { a, _ in a })
        nodes = shown.enumerated().map { i, file in
            // Golden-angle spiral start, so the first frames already look tidy.
            let r = 18 * sqrt(Double(i) + 1), a = Double(i) * 2.39996
            return Node(url: file.url, key: file.key, title: file.title,
                        p: previous[file.key] ?? CGPoint(x: r * cos(a), y: r * sin(a)))
        }
        edges = links.compactMap { $0.count == 2 && $0[0] < nodes.count && $0[1] < nodes.count ? ($0[0], $0[1]) : nil }
        neighbours = Array(repeating: [], count: nodes.count)
        for (a, b) in edges {
            nodes[a].degree += 1; nodes[b].degree += 1
            neighbours[a].insert(b); neighbours[b].insert(a)
        }
        dragging = nil
        total = index.files.count + index.skipped
        linkCount = edges.count
        // A graph that only gained or lost a few files barely moves; a new one settles off screen first,
        // so the window opens on a finished picture instead of zooming while it sorts itself out.
        // This runs on the main thread, so it is kept short: a quarter of a second once, when the
        // window opens, and a twentieth for a later change (the rest eases in on screen).
        heat = previous.isEmpty ? 1 : 0.25
        let budget = previous.isEmpty ? 400 : 60
        let limit = previous.isEmpty ? 0.25 : 0.05
        let start = Date()
        for _ in 0..<budget where heat >= 0.004 && Date().timeIntervalSince(start) < limit { advance() }
        updateSettled()
        revision += 1
        return true
    }

    func index(ofKey key: String?) -> Int? { key.flatMap { key in nodes.firstIndex { $0.key == key } } }

    /// Finish the layout now (Reduce Motion: no animation at all).
    func settleNow() {
        let start = Date()
        while heat >= 0.004, Date().timeIntervalSince(start) < 1.5 { advance() }
        heat = 0
        updateSettled()
        revision += 1
    }

    func reheat() {
        heat = max(heat, 0.3)
        updateSettled()
    }

    func touch() { revision += 1 }

    func step() {
        guard !settled else { return }
        advance()
        updateSettled()
    }

    private func advance() {
        guard !nodes.isEmpty else { heat = 0; return }
        let n = nodes.count
        var force = Array(repeating: CGVector.zero, count: n)
        // Every pair pushes apart.
        for i in 0..<n {
            for j in (i + 1)..<n {
                var dx = nodes[i].p.x - nodes[j].p.x, dy = nodes[i].p.y - nodes[j].p.y
                if dx == 0 && dy == 0 { dx = .random(in: -1...1); dy = .random(in: -1...1) }
                let d2 = max(dx * dx + dy * dy, 30)
                let f = 2600 / d2
                let d = sqrt(d2)
                force[i].dx += dx / d * f; force[i].dy += dy / d * f
                force[j].dx -= dx / d * f; force[j].dy -= dy / d * f
            }
        }
        // Links pull together.
        for (a, b) in edges {
            let dx = nodes[b].p.x - nodes[a].p.x, dy = nodes[b].p.y - nodes[a].p.y
            let d = max(sqrt(dx * dx + dy * dy), 1)
            let f = (d - 80) * 0.04
            force[a].dx += dx / d * f; force[a].dy += dy / d * f
            force[b].dx -= dx / d * f; force[b].dy -= dy / d * f
        }
        for i in 0..<n where i != dragging && !pinned.contains(nodes[i].key) {
            // Gentle pull to the middle keeps unlinked files from drifting off.
            force[i].dx -= nodes[i].p.x * 0.012
            force[i].dy -= nodes[i].p.y * 0.012
            nodes[i].v = CGVector(dx: (nodes[i].v.dx + force[i].dx * heat) * 0.6,
                                  dy: (nodes[i].v.dy + force[i].dy * heat) * 0.6)
            nodes[i].p.x += max(-30, min(30, nodes[i].v.dx))
            nodes[i].p.y += max(-30, min(30, nodes[i].v.dy))
        }
        heat *= 0.985
    }

    func move(_ i: Int, to p: CGPoint) {
        guard nodes.indices.contains(i) else { return }
        nodes[i].p = p
        nodes[i].v = .zero
        if i == dragging { movedSinceGrab = true }
        reheat()
    }

    /// Let go of a dragged file: it stays where it was dropped, and the rest stop where they are
    /// rather than drifting on after the pointer has stopped. Only the movement the drag started
    /// is stopped: a layout that was still settling when the file was picked up carries on.
    func drop(_ i: Int) {
        guard nodes.indices.contains(i) else { return }
        pinned.insert(nodes[i].key)
        nodes[i].v = .zero
        heat = heatAtGrab
        for j in nodes.indices { nodes[j].v = .zero }
        updateSettled()
        revision += 1
    }

    var bounds: CGRect {
        guard let first = nodes.first else { return .zero }
        var r = CGRect(origin: first.p, size: .zero)
        for node in nodes { r = r.union(CGRect(origin: node.p, size: .zero)) }
        return r
    }
}

struct GraphView: View {
    let workspace: Workspace
    let commands: GraphCommands
    /// True until you zoom or pan: the picture is then yours, and a resize keeps it instead of fitting again.
    @State private var autoFit = true
    @State private var model = GraphModel()
    @State private var hovered: Int?
    /// The file picked with the arrow keys.
    @State private var selected: Int?
    @State private var dragStart: CGPoint?
    /// True while the pointer is down in a drag; SwiftUI sets it back itself when the drag ends
    /// or is taken away (the window losing the pointer mid-drag), which `onEnded` doesn't hear of.
    @GestureState private var pressing = false
    /// Scale and offset, fixed once the layout has settled so the picture doesn't zoom by itself.
    @State private var fitted: (scale: CGFloat, offset: CGPoint, size: CGSize)?
    @State private var size: CGSize = .zero
    /// Where the view was when a pan or pinch began.
    @State private var gestureBase: (scale: CGFloat, offset: CGPoint)?
    @State private var showHelp = false
    @State private var loadTask: Task<Void, Never>?
    /// The newest index waiting to be drawn, and which run of the loader is current.
    @State private var pending: FolderIndex?
    @State private var loadRun = 0
    @State private var lastPass: ContinuousClock.Instant?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let index = workspace.index {
                if index.files.count < 2 {
                    ContentUnavailableView("Nothing to Draw", systemImage: "point.3.connected.trianglepath.dotted",
                                           description: Text("The graph needs at least two Markdown files in this folder."))
                } else {
                    graph
                        .onAppear { load(index) }
                        .onChange(of: index.generation) { load(index) }
                }
            } else if workspace.root == nil {
                ContentUnavailableView("No Folder", systemImage: "folder",
                                       description: Text("Open a folder to see how its files link together."))
            } else {
                ProgressView("Reading the folder…")
            }
        }
        .frame(minWidth: 360, minHeight: 280)
        .background(.background)
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
    }

    /// The links are worked out off the main thread (each one may need the disk). When the folder
    /// changes but the files and links don't, nothing is laid out again; when they do, the selection
    /// and the zoom are kept. One pass runs at a time and takes the newest index when it is free, at
    /// most every two seconds, so a folder that keeps changing can't keep the picture moving; and a
    /// change waits while a file is being dragged, so the drag isn't cut short.
    private func load(_ index: FolderIndex) {
        pending = index
        guard loadTask == nil else { return }
        loadRun += 1
        let run = loadRun
        loadTask = Task {
            while pending != nil, !Task.isCancelled {
                // Two seconds from the last pass, whether or not one was running when this
                // change came; then whatever is newest by then.
                if let last = lastPass {
                    let wait = Duration.seconds(2) - (ContinuousClock.now - last)
                    if wait > .zero { try? await Task.sleep(for: wait) }
                }
                guard !Task.isCancelled, let index = pending else { break }
                pending = nil
                let work = Task.detached(priority: .userInitiated) { index.edges(limit: GraphModel.nodeLimit) }
                let links = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                while dragStart != nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled else { break }
                apply(index, links: links)
                lastPass = .now
            }
            if loadRun == run { loadTask = nil }
        }
    }

    private func apply(_ index: FolderIndex, links: [[Int]]) {
        let first = model.nodes.isEmpty
        let hoveredKey = hovered.flatMap { model.nodes.indices.contains($0) ? model.nodes[$0].key : nil }
        let selectedKey = selected.flatMap { model.nodes.indices.contains($0) ? model.nodes[$0].key : nil }
        guard model.load(index, links: links) else { return }
        hovered = model.index(ofKey: hoveredKey)
        selected = model.index(ofKey: selectedKey)
        if reduceMotion { model.settleNow() }
        if first { fitted = nil }
    }

    private var graph: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: model.settled || reduceMotion)) { timeline in
                Canvas { context, size in
                    _ = timeline.date
                    _ = model.revision
                    model.step()
                    draw(&context, size: size)
                }
            }
            .onAppear { size = geo.size }
            .onChange(of: geo.size) { old, new in
                size = new
                // Your own zoom survives a resize, kept about the middle of the window.
                if !autoFit, let f = fitted, f.size == old {
                    fitted = (f.scale, CGPoint(x: f.offset.x + (new.width - old.width) / 2, y: f.offset.y + (new.height - old.height) / 2), new)
                }
            }
        }
        .onChange(of: commands.token) {
            for action in commands.take() {
                switch action {
                case .zoom(let factor): zoom(from: fit(size), by: factor)
                case .fit: zoomToFit()
                case .pan(let by):
                    let base = fit(size)
                    autoFit = false
                    fitted = (base.scale, CGPoint(x: base.offset.x + by.width, y: base.offset.y + by.height), size)
                    model.touch()
                }
            }
        }
        .onAppear { commands.listening = true }
        .onDisappear { commands.listening = false }
        .gesture(drag)
        .onChange(of: pressing) {
            // A drag that was taken away never reached onEnded: let go of what it held, so the
            // next drag starts clean and a waiting re-layout isn't kept waiting. (A moment
            // later, so an ordinary ending is handled by onEnded first.)
            guard !pressing else { return }
            DispatchQueue.main.async {
                guard !pressing, dragStart != nil else { return }
                if let held = model.dragging, model.movedSinceGrab { release(held) }
                model.dragging = nil
                dragStart = nil
                gestureBase = nil
                model.touch()
            }
        }
        .onContinuousHover { phase in
            let now: Int? = if case .active(let p) = phase { hit(p) } else { nil }
            if now != hovered {
                hovered = now
                (now == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
                model.touch()
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            step(press.key)
            return .handled
        }
        .onKeyPress(.return) { open(selected); return selected == nil ? .ignored : .handled }
        .onKeyPress(.space) { open(selected); return selected == nil ? .ignored : .handled }
        .onKeyPress(.escape) {
            guard selected != nil else { return .ignored }
            selected = nil
            model.touch()
            return .handled
        }
        .onAppear { focused = true }
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                let base = gestureBase ?? fit(size)
                gestureBase = base
                zoom(from: base, by: value.magnification)
            }
            .onEnded { _ in gestureBase = nil })
        // VoiceOver reads the graph as a list of files, each a button that opens it. Applied to the
        // drawing only, so the buttons laid over it below stay reachable.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Graph of \(model.nodes.count) files and \(model.linkCount) links")
        .accessibilityChildren {
            let _ = model.revision
            ForEach(Array(model.nodes.enumerated()), id: \.element.key) { i, node in
                Button(node.title) { open(i) }
                    .accessibilityValue(node.degree == 0 ? "No links" : "Linked with \(node.degree) \(node.degree == 1 ? "file" : "files")")
                    .accessibilityAddTraits(node.key == workspace.fileKey ? .isSelected : [])
            }
        }
        .overlay(alignment: .bottomLeading) { footer }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 0) {
                control("Zoom Out", "minus.magnifyingglass", hint: "Zoom Out (⌘−)") { zoom(from: fit(size), by: 1 / 1.3) }
                control("Zoom In", "plus.magnifyingglass", hint: "Zoom In (⌘+)") { zoom(from: fit(size), by: 1.3) }
                control("Zoom to Fit", "arrow.up.left.and.down.right.magnifyingglass", hint: "Zoom to Fit (⌘0)") { zoomToFit() }
                control("How to Use the Graph", "questionmark.circle", hint: "How to Use the Graph") { showHelp.toggle() }
                    .popover(isPresented: $showHelp, arrowEdge: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Click a file to open it.")
                            Text("Drag a file to move it; drag the background or scroll to pan.")
                            Text("Pinch, ⌘-scroll, turn a mouse wheel or press ⌘+ and ⌘− to zoom; ⌘0 fits everything.")
                            Text("Arrow keys move between files; Return opens the one selected, Esc lets go of it.")
                        }
                        .font(.callout)
                        .padding(14)
                        .frame(width: 320, alignment: .leading)
                    }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 4)
            .background(.regularMaterial, in: .capsule)
            .padding(8)
        }
    }

    /// One of the buttons over the corner: the whole 30 × 26 box is the target, with a tooltip.
    private func control(_ title: String, _ symbol: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(width: 30, height: 26)
                .contentShape(.rect)
        }
        .help(hint)
    }

    private func zoomToFit() {
        autoFit = true
        fitted = nil
        model.touch()
    }

    private var footer: some View {
        let _ = model.revision
        let shown = model.nodes.count
        let files = model.total > shown ? "First \(shown.formatted()) of \(model.total.formatted()) files" : "\(shown) files"
        return Text("\(files) · \(model.linkCount) \(model.linkCount == 1 ? "link" : "links")")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: .capsule)
            .padding(8)
    }

    /// Scale about the middle of the window.
    private func zoom(from base: (scale: CGFloat, offset: CGPoint), by factor: CGFloat) {
        let scale = min(max(base.scale * factor, 0.05), 4)
        autoFit = false
        let k = scale / base.scale, cx = size.width / 2, cy = size.height / 2
        fitted = (scale, CGPoint(x: cx - (cx - base.offset.x) * k, y: cy - (cy - base.offset.y) * k), size)
        model.touch()
    }

    private func open(_ i: Int?) {
        guard let i, model.nodes.indices.contains(i) else { return }
        workspace.open(model.nodes[i].url)
        workspace.window?.makeKeyAndOrderFront(nil)
    }

    /// Arrow keys: the nearest file in that direction from the selected (or open) one.
    private func step(_ key: KeyEquivalent) {
        let nodes = model.nodes
        guard !nodes.isEmpty else { return }
        guard let from = selected ?? nodes.firstIndex(where: { $0.key == workspace.fileKey }), nodes.indices.contains(from) else {
            selected = 0
            model.touch()
            return
        }
        let origin = nodes[from].p
        var best: (Int, CGFloat)?
        for (i, node) in nodes.enumerated() where i != from {
            let dx = node.p.x - origin.x, dy = node.p.y - origin.y
            let along: CGFloat, across: CGFloat
            switch key {
            case .leftArrow: (along, across) = (-dx, dy)
            case .rightArrow: (along, across) = (dx, dy)
            case .upArrow: (along, across) = (-dy, dx)
            default: (along, across) = (dy, dx)
            }
            guard along > 0, abs(across) <= along * 2 else { continue }
            let cost = along + abs(across) * 2
            if cost < (best?.1 ?? .infinity) { best = (i, cost) }
        }
        if let best {
            selected = best.0
            // Zoomed in, the nearest file may be outside the window: bring it just inside. (Only
            // then: a fitted graph keeps every file further in than this, so it is never moved.)
            let f = fit(size), p = toView(nodes[best.0].p, f), margin: CGFloat = 16
            let dx = p.x < margin ? margin - p.x : p.x > size.width - margin ? size.width - margin - p.x : 0
            let dy = p.y < margin ? margin - p.y : p.y > size.height - margin ? size.height - margin - p.y : 0
            if dx != 0 || dy != 0 {
                autoFit = false
                fitted = (f.scale, CGPoint(x: f.offset.x + dx, y: f.offset.y + dy), size)
            }
            model.touch()
            // The keyboard is in the drawing, not on a row: say where the selection went.
            AccessibilityNotification.Announcement(nodes[best.0].title).post()
        }
    }

    // MARK: Geometry

    private func fit(_ size: CGSize) -> (scale: CGFloat, offset: CGPoint) {
        // A fit worked out for another window size (the window is still opening, or was resized) is stale.
        if let fitted, fitted.size == size { return (fitted.scale, fitted.offset) }
        // Room for labels at the sides, the title bar above, and labels and the footer below,
        // in points on screen, so a small folder fills the window as well as a big one.
        let b = model.bounds
        let left: CGFloat = 70, right: CGFloat = 70, top: CGFloat = 44, bottom: CGFloat = 64
        let width = max(size.width - left - right, 40), height = max(size.height - top - bottom, 40)
        let scale = min(width / max(b.width, 1), height / max(b.height, 1), Self.fitLimit)
        let offset = CGPoint(x: left + width / 2 - b.midX * scale, y: top + height / 2 - b.midY * scale)
        return (scale, offset)
    }

    private func toView(_ p: CGPoint, _ f: (scale: CGFloat, offset: CGPoint)) -> CGPoint {
        CGPoint(x: p.x * f.scale + f.offset.x, y: p.y * f.scale + f.offset.y)
    }

    /// Zoom to Fit goes no closer than this: two or three files don't need to be drawn huge.
    static let fitLimit: CGFloat = 3

    /// A file's dot on screen: bigger the more it links, and growing with the zoom only so far.
    private func radius(_ node: GraphModel.Node, scale: CGFloat) -> CGFloat {
        (5 + min(CGFloat(node.degree), 8) * 1.4) * min(max(scale, 0.6), 1.6)
    }

    private func hit(_ point: CGPoint) -> Int? {
        let f = fit(size)
        var best: (Int, CGFloat)?
        for (i, node) in model.nodes.enumerated() {
            let p = toView(node.p, f)
            let d = hypot(p.x - point.x, p.y - point.y)
            if d <= radius(node, scale: f.scale) + 6, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressing) { _, state, _ in state = true }
            .onChanged { value in
                if dragStart == nil {
                    dragStart = value.startLocation
                    model.dragging = hit(value.startLocation)
                    gestureBase = fit(size)
                }
                guard let base = gestureBase, hypot(value.translation.width, value.translation.height) > 3 else { return }
                if let i = model.dragging {
                    // Hold the view still while a file is being moved.
                    if fitted?.size != size { fitted = (base.scale, base.offset, size) }
                    model.move(i, to: CGPoint(x: (value.location.x - base.offset.x) / base.scale,
                                              y: (value.location.y - base.offset.y) / base.scale))
                } else {
                    // Dragging the background pans.
                    autoFit = false
                    NSCursor.closedHand.set()
                    fitted = (base.scale, CGPoint(x: base.offset.x + value.translation.width,
                                                  y: base.offset.y + value.translation.height), size)
                }
                model.touch()
            }
            .onEnded { value in
                let moved = hypot(value.translation.width, value.translation.height) > 3
                let held = model.dragging
                let wasDragging = held != nil
                if !moved {
                    // A click on a file opens it; a click on the background lets go of the selection.
                    // (Either way the selection goes: the arrow keys then start from the open file.)
                    if model.dragging != nil { selected = nil; open(model.dragging) } else { selected = nil }
                } else if !wasDragging {
                    NSCursor.arrow.set()
                }
                // A file let go of stays where it is dropped, and nothing else keeps moving.
                if moved, let held { release(held) }
                model.dragging = nil
                dragStart = nil
                gestureBase = nil
                model.touch()
            }
    }

    /// A dragged file let go of: it stays there. With Reduce Motion nothing moved while it was
    /// dragged, so the rest find their places around it at once instead.
    private func release(_ held: Int) {
        model.drop(held)
        if reduceMotion { model.reheat(); model.settleNow() }
    }

    // MARK: Drawing

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let nodes = model.nodes
        let f = fit(size)
        // Once nothing moves, keep this scale (set outside the drawing pass).
        if fitted?.size != size, model.settled, size.width > 0 {
            DispatchQueue.main.async { if fitted?.size != size { fitted = (f.scale, f.offset, size) } }
        }
        let currentKey = workspace.fileKey
        let current = currentKey.flatMap { key in nodes.firstIndex { $0.key == key } }
        let hovered = hovered.flatMap { nodes.indices.contains($0) ? $0 : nil }
        let selected = selected.flatMap { nodes.indices.contains($0) ? $0 : nil }
        let focus = hovered ?? selected ?? current
        let near = focus.map { model.neighbours[$0].union([$0]) } ?? []
        let accent = Color.accentColor
        let dimOthers = hovered != nil || selected != nil

        // Two strokes for all the links, not one each.
        var plain = Path(), lit = Path()
        for (a, b) in model.edges where nodes.indices.contains(a) && nodes.indices.contains(b) {
            let from = toView(nodes[a].p, f), to = toView(nodes[b].p, f)
            if focus != nil && (a == focus || b == focus) { lit.move(to: from); lit.addLine(to: to) }
            else { plain.move(to: from); plain.addLine(to: to) }
        }
        context.stroke(plain, with: .color(.secondary.opacity(dimOthers ? 0.12 : 0.35)), lineWidth: 1)
        context.stroke(lit, with: .color(accent.opacity(0.9)), lineWidth: 1.6)

        let showAllLabels = nodes.count <= 60
        for (i, node) in nodes.enumerated() {
            let p = toView(node.p, f)
            let r = radius(node, scale: f.scale)
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            let isCurrent = i == current
            let emphasised = isCurrent || i == hovered || i == selected
            let faded = dimOthers && !near.contains(i)
            let fill: Color = isCurrent ? accent : near.contains(i) && focus != nil ? accent.opacity(0.55)
                : .secondary.opacity(faded ? 0.18 : 0.45)
            context.fill(Path(ellipseIn: rect), with: .color(fill))
            // The open file is told by its fill; a ring marks only the selection and the pointer.
            if i == hovered || i == selected {
                context.stroke(Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)),
                               with: .color(i == selected ? Color.primary.opacity(0.7) : accent.opacity(0.5)), lineWidth: 2)
            }
            if showAllLabels || near.contains(i) || node.degree >= 4 {
                let label = Text(node.title)
                    .font(.system(size: 11, weight: emphasised ? .semibold : .regular))
                    .foregroundStyle(faded ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                context.draw(label, at: CGPoint(x: p.x, y: p.y + r + 9), anchor: .center)
            }
        }
    }
}

import CoreGraphics
import CryptoKit
import Foundation

// MARK: - The tree, as much of it as the walk needs

/// One node of an accessibility tree, flattened.
public struct AXNode: Sendable, Equatable {
    public var role: String
    public var subrole: String?
    public var title: String?
    public var value: String?
    /// `AXDescription` — the label a screen reader would read for an unlabelled control.
    public var description: String?
    public var frame: CGRect?
    /// Indentation in the outline: depth below the root of the stage that emitted this node.
    public var depth: Int
    /// Whether an ancestor is a control: the text inside a button is the button's label, not
    /// something on the page.
    public var isInsideControl: Bool
    /// What `value` was cut from, when it was cut: the part on screen where the app says which
    /// part that is, else all of it. Only ever checked for sensitive text; never stored or sent.
    public var uncutValue: String?

    public init(
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        value: String? = nil,
        description: String? = nil,
        frame: CGRect? = nil,
        depth: Int = 0,
        isInsideControl: Bool = false,
        uncutValue: String? = nil
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.value = value
        self.description = description
        self.frame = frame
        self.depth = depth
        self.isInsideControl = isInsideControl
        self.uncutValue = uncutValue
    }

    /// Everything the outline prints for this node, in order.
    var texts: [String] { [title, description, value].compactMap { $0?.nonEmpty } }
    var hasText: Bool { !texts.isEmpty }
}

/// What one IPC round-trip returns about one element.
///
/// `value` is a *call*, not a stored property, and that is the whole point: the walk decides not
/// to read the value of a secure text field, rather than reading it and throwing it away. The
/// fixture source in the tests records every call, so the invariant is testable.
public struct AXElementRead {
    public var role: String?
    public var subrole: String?
    public var title: String?
    public var description: String?
    /// `AXURL`, which only an `AXWebArea` (and a Finder window) carries.
    public var url: String?
    public var frame: CGRect?
    public var children: [any AXElementSource]
    public var parent: (any AXElementSource)?
    public var value: () -> String?
    /// The part of a long value that is scrolled into view, where the element can say. A call for
    /// the same reason `value` is one: it is never made for a secure field.
    public var visibleValue: () -> String?

    public init(
        role: String? = nil,
        subrole: String? = nil,
        title: String? = nil,
        description: String? = nil,
        url: String? = nil,
        frame: CGRect? = nil,
        children: [any AXElementSource] = [],
        parent: (any AXElementSource)? = nil,
        value: @escaping () -> String? = { nil },
        visibleValue: @escaping () -> String? = { nil }
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.description = description
        self.url = url
        self.frame = frame
        self.children = children
        self.parent = parent
        self.value = value
        self.visibleValue = visibleValue
    }
}

/// The seam that keeps the walk testable: the real `AXUIElement` and a fixture tree both
/// implement it, and no test ever touches the live accessibility API.
public protocol AXElementSource: AnyObject {
    /// Identity for the visited sets. Two `AXUIElement`s can be different objects and the same
    /// element, so the live implementation compares with `CFEqual`, not by pointer.
    var identity: AnyHashable { get }
    /// One round-trip. Called at most once per element per walk.
    func read() -> AXElementRead
}

// MARK: - Roles

/// Which roles carry text, which are scaffolding, and which container is "the content".
public enum AXRoles {
    /// Emitted when they carry a title, a description or a value.
    public static let textBearing: Set<String> = [
        "AXStaticText", "AXTextField", "AXTextArea", "AXHeading", "AXLink", "AXButton",
        "AXMenuItem", "AXMenuBarItem", "AXCell", "AXTab", "AXRadioButton", "AXRow",
        "AXCheckBox", "AXPopUpButton", "AXComboBox", "AXImage", "AXDisclosureTriangle",
    ]
    /// Descended into, but only emitted when they have a title of their own.
    public static let containers: Set<String> = [
        "AXGroup", "AXScrollArea", "AXSplitGroup", "AXWebArea", "AXList", "AXTable",
        "AXOutline", "AXTabGroup", "AXToolbar", "AXSplitter", "AXLayoutArea", "AXUnknown",
        "AXScrollBar", "AXWindow", "AXApplication", "AXSheet", "AXDrawer",
    ]
    /// What a window offers rather than what it says. The outline prints these last, so a sidebar
    /// or a toolbar never takes the room the page needs.
    public static let controls: Set<String> = [
        "AXButton", "AXMenuItem", "AXMenuBarItem", "AXTab", "AXRadioButton", "AXCheckBox",
        "AXPopUpButton", "AXMenuButton", "AXDisclosureTriangle", "AXImage",
    ]
    /// A password field, whose value is never read. Web password inputs carry it as a *subrole*
    /// on an `AXTextField`, so both are checked.
    public static let secureTextField = "AXSecureTextField"
    /// The main content container, in preference order.
    public static let webArea = "AXWebArea"
    public static let contentCandidates: Set<String> = ["AXScrollArea", "AXGroup"]

    public static func isSecure(role: String?, subrole: String?) -> Bool {
        role == secureTextField || subrole == secureTextField
    }
}

// MARK: - Limits

/// What one walk may spend, in one value so the walk takes one argument.
///
/// These were the five `AX_*` `.env` keys until #87; nobody tuned them, so the shipped values
/// are the defaults below and only tests pass anything else.
public struct AXWalkLimits: Sendable, Equatable {
    /// The node budget one walk may spend, across all four stages.
    public var maxNodes: Int
    /// A safety net per stage. The Claude app keeps its conversation 36–39 levels under the
    /// window, so this sits well past that; the node budget and the deadline bound the cost.
    /// Children left behind here make the walk unfinished.
    public var maxDepth: Int
    /// The wall-clock deadline for one walk; it returns whatever it has and grades `.partial`.
    public var timeoutMs: Int
    /// The outline is cut to this many characters, head and tail.
    public var maxTextChars: Int
    /// Below this, a window with a tree is still graded `.partial`. It was 80 while every line
    /// carried its role and indentation; 35 grades the same windows the same way without them.
    public var minTextChars: Int
    /// `kAXValueAttribute` never contributes more than this to one line.
    public static let maxValueChars = 200

    public init(
        maxNodes: Int = 400,
        maxDepth: Int = 60,
        timeoutMs: Int = 250,
        maxTextChars: Int = 3_000,
        minTextChars: Int = 35
    ) {
        self.maxNodes = maxNodes
        self.maxDepth = maxDepth
        self.timeoutMs = timeoutMs
        self.maxTextChars = maxTextChars
        self.minTextChars = minTextChars
    }
}

// MARK: - The walk

public struct AXWalkResult: Sendable {
    public var nodes: [AXNode]
    public var focused: AXNode?
    /// The window's own frame, which is what the outline tests "on screen" against.
    public var windowFrame: CGRect?
    /// The `AXURL` of the `AXWebArea` stage 3 found, when it found one. Free: that element was
    /// read anyway, so the page address costs no extra round-trip and no extra deadline (#55).
    public var webURL: String?
    /// Whether stage 3 found an `AXWebArea` at all. A window that the OS says is showing a web
    /// document but that exposes no web area is a Chromium tree that has not been built yet.
    public var foundWebArea: Bool = false
    /// `false` when the node budget, the deadline or the depth limit left part of the window
    /// unread — which is what turns a snapshot with plenty of text into `.partial`.
    public var finished: Bool
}

/// Focused-first, because a breadth-first walk from the window root spends its whole budget on
/// tab strips and toolbars and never reaches a Gmail message body (#50).
///
/// Four stages, one shared node budget, one depth limit per stage and one deadline:
///
/// 1. the focused element's **ancestry**, titled nodes only — the breadcrumbs (tab, section);
/// 2. the focused element's **subtree** — what the user is actually looking at;
/// 3. the **main content container**: the largest `AXWebArea`, else the largest `AXScrollArea`/`AXGroup`;
/// 4. **the rest of the window**.
///
/// Emission and expansion are tracked separately: an ancestor emitted in stage 1 is *not* marked
/// expanded, so stage 4 can still descend through it, and nothing is emitted twice.
public struct AXWalker {
    let limits: AXWalkLimits
    let deadline: Date
    let now: () -> Date

    public init(limits: AXWalkLimits, deadline: Date, now: @escaping () -> Date = { Date() }) {
        self.limits = limits
        self.deadline = deadline
        self.now = now
    }

    public func walk(window: any AXElementSource, focused: (any AXElementSource)?) -> AXWalkResult {
        var state = State()

        var focusedNode: AXNode?
        if let focused {
            // Stage 1: ancestry, root-first, so the outline reads as breadcrumbs.
            var chain: [any AXElementSource] = []
            var cursor: (any AXElementSource)? = focused.read().parent
            var guardrail = 0
            while let element = cursor, guardrail < limits.maxDepth {
                guardrail += 1
                if element.identity == window.identity { chain.append(element); break }
                chain.append(element)
                cursor = element.read().parent
            }
            for (offset, element) in chain.reversed().enumerated() {
                let read = element.read()
                // Titled only: an untitled group is not a breadcrumb, it is scaffolding.
                guard read.title?.nonEmpty != nil else { continue }
                emit(element, read: read, depth: offset, into: &state)
            }

            // Stage 2: the focused element and everything under it.
            let read = focused.read()
            focusedNode = node(for: read, depth: chain.count)
            bfs(from: focused, depth: chain.count, into: &state)
        }

        // Stage 3: the main content container.
        var webURL: String?
        var foundWebArea = false
        if let content = mainContent(of: window, state: &state) {
            let read = content.read()
            if read.role == AXRoles.webArea {
                foundWebArea = true
                webURL = read.url?.nonEmpty
            }
            bfs(from: content, depth: 1, into: &state)
        }

        // Stage 4: whatever is left of the window.
        bfs(from: window, depth: 0, into: &state)

        return AXWalkResult(
            nodes: state.nodes, focused: focusedNode, windowFrame: window.read().frame,
            webURL: webURL, foundWebArea: foundWebArea,
            // A subtree one stage dropped may have been read by another that started nearer.
            finished: !state.stopped && state.tooDeep.isSubset(of: state.expanded)
        )
    }

    // MARK: Stages

    private struct State {
        var nodes: [AXNode] = []
        var emitted: Set<AnyHashable> = []
        var expanded: Set<AnyHashable> = []
        /// Children the depth limit kept out of a stage's queue.
        var tooDeep: Set<AnyHashable> = []
        var stopped = false
    }

    private func exhausted(_ state: State) -> Bool {
        state.nodes.count >= limits.maxNodes || now() >= deadline
    }

    /// Breadth-first from one root, bounded by the shared budget and this stage's own depth limit.
    private func bfs(from root: any AXElementSource, depth rootDepth: Int, into state: inout State) {
        var queue: [(element: any AXElementSource, depth: Int, inControl: Bool)] = [(root, rootDepth, false)]
        var index = 0
        while index < queue.count {
            if exhausted(state) { state.stopped = true; return }
            let (element, depth, inControl) = queue[index]
            index += 1
            guard !state.expanded.contains(element.identity) else { continue }
            state.expanded.insert(element.identity)

            let read = element.read()
            emit(element, read: read, depth: depth, inControl: inControl, into: &state)
            guard depth - rootDepth < limits.maxDepth else {
                state.tooDeep.formUnion(read.children.map(\.identity))
                continue
            }
            let childInControl = inControl || AXRoles.controls.contains(read.role ?? "")
            for child in read.children {
                queue.append((child, depth + 1, childInControl))
            }
        }
    }

    /// The largest `AXWebArea` if there is one, else the largest `AXScrollArea`/`AXGroup`. The
    /// largest and not the first: the Claude app puts a nearly empty web area for its title bar
    /// ahead of the one that holds the conversation. One that fills half the window ends the
    /// search, so a browser pays for nothing past its page. Found
    /// breadth-first with its own small budget: this is a lookup, not a walk, and it must not eat
    /// the node budget the content itself needs.
    private func mainContent(of window: any AXElementSource, state: inout State) -> (any AXElementSource)? {
        var queue: [(element: any AXElementSource, depth: Int)] = [(window, 0)]
        var index = 0
        var best: (element: any AXElementSource, area: CGFloat)?
        var bestWeb: (element: any AXElementSource, area: CGFloat)?
        let windowArea = AXWalker.area(window.read().frame)
        var seen = 0
        while index < queue.count, seen < AXWalker.contentSearchBudget {
            if now() >= deadline { state.stopped = true; break }
            let (element, depth) = queue[index]
            index += 1
            seen += 1
            let read = element.read()
            let area = AXWalker.area(read.frame)
            if read.role == AXRoles.webArea {
                if windowArea > 0, area >= windowArea / 2 { return element }
                if area > (bestWeb?.area ?? -1) { bestWeb = (element, area) }
                continue
            }
            if let role = read.role, AXRoles.contentCandidates.contains(role) {
                if area > (best?.area ?? 0) { best = (element, area) }
            }
            guard depth < AXWalker.contentSearchDepth else { continue }
            for child in read.children { queue.append((child, depth + 1)) }
        }
        return bestWeb?.element ?? best?.element
    }

    private static func area(_ frame: CGRect?) -> CGFloat {
        (frame?.width ?? 0) * (frame?.height ?? 0)
    }

    /// A web area sits a few levels under the window in every browser; a scroll area is shallower
    /// still. Twelve levels and 120 elements find both without paying for the whole tree.
    static let contentSearchDepth = 12
    static let contentSearchBudget = 120

    // MARK: Emitting

    private func emit(
        _ element: any AXElementSource, read: AXElementRead, depth: Int, inControl: Bool = false,
        into state: inout State
    ) {
        guard !state.emitted.contains(element.identity) else { return }
        guard var candidate = node(for: read, depth: depth) else { return }
        candidate.isInsideControl = inControl
        state.emitted.insert(element.identity)
        state.nodes.append(candidate)
    }

    /// `nil` for a node with nothing to say: an untitled container is scaffolding, not content.
    private func node(for read: AXElementRead, depth: Int) -> AXNode? {
        let role = read.role ?? "AXUnknown"
        let isSecure = AXRoles.isSecure(role: role, subrole: read.subrole)
        // The one privacy invariant of the walk: `read.value` is a call, and for a secure field
        // it is never made. The role and the label still go in, so the outline can say a password
        // field is focused without saying what is in it.
        let whole = isSecure ? nil : read.value()?.nonEmpty
        let value = whole?.truncated(to: AXWalkLimits.maxValueChars)
        let wasCut = (whole?.count ?? 0) > AXWalkLimits.maxValueChars

        var node = AXNode(
            role: role,
            subrole: read.subrole?.nonEmpty,
            title: read.title?.nonEmpty,
            value: value,
            description: read.description?.nonEmpty,
            frame: read.frame,
            depth: depth,
            uncutValue: wasCut ? (read.visibleValue()?.nonEmpty ?? whole) : nil
        )
        // A container earns a line only when it is titled; a text-bearing role earns one whenever
        // it carries anything at all. A secure field is always worth a line, value or not.
        if isSecure { node.value = nil; return node }
        if AXRoles.textBearing.contains(role) { return node.hasText ? node : nil }
        if AXRoles.containers.contains(role) { return node.title != nil ? node : nil }
        return node.hasText ? node : nil
    }
}

// MARK: - Outline

/// The deterministic text form of a walk: what gets hashed, stored and (from #54) sent.
public enum AXOutline {
    /// Three sections, in the order a reader needs them: the text on screen, the text scrolled
    /// off it, then the controls. Inside a section the walk's order stands. A line is the bare
    /// text, with a mark only where the kind matters: `# ` for a heading, `[TextField] ` for
    /// something being typed into. A text that appears twice keeps its first section only.
    ///
    /// When it is too long the later sections give way first, so controls never push out the page.
    /// The section being cut keeps its head and its tail.
    ///
    /// `windowFrame` nil means nothing is known to be off screen.
    public static func render(
        nodes: [AXNode], focused: AXNode?, windowFrame: CGRect? = nil, maxChars: Int
    ) -> String {
        outline(nodes: nodes, focused: focused, windowFrame: windowFrame, maxChars: maxChars).text
    }

    /// `render`, with whether anything was left out: a line past `maxChars`, or the end of a long
    /// value. A cut outline is what asks for the screenshot.
    static func outline(
        nodes: [AXNode], focused: AXNode?, windowFrame: CGRect? = nil, maxChars: Int
    ) -> (text: String, isCut: Bool) {
        let valueWasCut = nodes.contains { $0.uncutValue != nil }
        var sections: [Section: [String]] = [:]
        // Keyed by the text alone: a link and the static text inside it say one thing.
        var home: [String: Section] = [:]
        let placed = nodes.compactMap { node -> (section: Section, node: AXNode, key: String)? in
            guard node.hasText || isSecure(node) else { return nil }
            let key = isSecure(node) ? line(for: node) : node.texts.joined(separator: " | ")
            return (section(of: node, windowFrame: windowFrame), node, key)
        }
        for item in placed { home[item.key] = min(home[item.key] ?? item.section, item.section) }
        for item in placed where home[item.key] == item.section {
            home[item.key] = nil
            sections[item.section, default: []].append(line(for: item.node))
        }

        var text = ""
        if let focused, focused.hasText || isSecure(focused) {
            text = "focused: " + tagged(focused)
        }
        for section in Section.allCases {
            guard let lines = sections[section] else { continue }
            var body = lines.joined(separator: "\n")
            if let header = section.header { body = header + "\n" + body }
            let joined = text.isEmpty ? body : text + "\n" + body
            guard joined.count > maxChars else { text = joined; continue }
            // Whatever is left goes to this section; the ones after it are dropped.
            let room = maxChars - (text.isEmpty ? 0 : text.count + 1)
            if room >= minSectionChars {
                let cut = truncate(body, to: room)
                return (text.isEmpty ? cut : text + "\n" + cut, true)
            }
            return (truncate(joined, to: maxChars), true)
        }
        return (truncate(text, to: maxChars), valueWasCut || text.count > maxChars)
    }

    /// Every text the walk read that a picture of the window would show, uncut: what decides
    /// whether the picture may be sent. Controls count, and so does a node whose frame is missing
    /// or empty, since neither proves it is hidden.
    static func onScreenText(nodes: [AXNode], windowFrame: CGRect?) -> String {
        nodes.filter { node in
            guard let windowFrame, !windowFrame.isEmpty, let frame = node.frame, !frame.isEmpty
            else { return true }
            return frame.intersects(windowFrame)
        }
        .map { [$0.title, $0.description, $0.uncutValue ?? $0.value].compactMap { $0 }.joined(separator: " | ") }
        .joined(separator: "\n")
    }

    /// The headers are deliberately not plain words: the outline is indexed for search, and a
    /// search for "screen" or "controls" must not find every window.
    enum Section: Int, CaseIterable, Comparable {
        case onScreen, offScreen, controls

        var header: String? {
            switch self {
            case .onScreen: return nil
            case .offScreen: return "--- offscreen ---"
            case .controls: return "--- uicontrols ---"
            }
        }

        static func < (a: Section, b: Section) -> Bool { a.rawValue < b.rawValue }
    }

    /// How much of the budget the head keeps when a section has to be cut. The tail is worth
    /// keeping too: the newest message in a thread is at the bottom.
    static let headShare = 0.6
    /// Too little room to be worth starting a section in.
    static let minSectionChars = 60
    /// A control labelled at this length is saying something: Google Calendar's events are
    /// buttons that hold the time, the title and the place.
    static let contentLabelChars = 40

    static func section(of node: AXNode, windowFrame: CGRect?) -> Section {
        let isControl = node.isInsideControl || AXRoles.controls.contains(node.role)
            // The page's own title is content; the title of a toolbar or a group is furniture.
            || (AXRoles.containers.contains(node.role) && node.role != AXRoles.webArea)
        if isControl, !node.texts.contains(where: { $0.count >= contentLabelChars }) { return .controls }
        // No frame is no evidence, so the text stays where it is most useful.
        guard let windowFrame, !windowFrame.isEmpty, let frame = node.frame else { return .onScreen }
        let visible = frame.intersection(windowFrame)
        return visible.isNull || visible.isEmpty ? .offScreen : .onScreen
    }

    private static func isSecure(_ node: AXNode) -> Bool {
        AXRoles.isSecure(role: node.role, subrole: node.subrole)
    }

    private static let inputRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]

    private static func line(for node: AXNode) -> String {
        if isSecure(node) || inputRoles.contains(node.role) { return tagged(node) }
        return (node.role == "AXHeading" ? "# " : "") + node.texts.joined(separator: " | ")
    }

    /// The role in brackets, then the text. A secure field is the one node worth printing with
    /// nothing to print: that a password field has focus is exactly what a describer should know.
    private static func tagged(_ node: AXNode) -> String {
        let role = isSecure(node) ? AXRoles.secureTextField : node.role
        let name = role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
        return (["[\(name)]"] + (node.hasText ? [node.texts.joined(separator: " | ")] : []))
            .joined(separator: " ")
    }

    /// Head + tail, cut on line boundaries so the outline is always whole lines.
    static func truncate(_ text: String, to maxChars: Int) -> String {
        guard text.count > maxChars, maxChars > 0 else { return text }
        let marker = "\n…\n"
        guard maxChars > marker.count else { return String(text.prefix(maxChars)) }
        let budget = maxChars - marker.count
        let headBudget = Int(Double(budget) * headShare)
        let tailBudget = budget - headBudget
        let head = cutAtLineBoundary(String(text.prefix(headBudget)), fromEnd: true)
        let tail = cutAtLineBoundary(String(text.suffix(tailBudget)), fromEnd: false)
        return head + marker + tail
    }

    private static func cutAtLineBoundary(_ piece: String, fromEnd: Bool) -> String {
        if fromEnd {
            guard let index = piece.lastIndex(of: "\n") else { return piece }
            return String(piece[piece.startIndex..<index])
        }
        guard let index = piece.firstIndex(of: "\n") else { return piece }
        return String(piece[piece.index(after: index)...])
    }

    /// SHA-256 of the outline, hex. #53 compares this tick's hash with the last one to decide
    /// whether the window's *content* changed, which pixels cannot answer.
    public static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Small helpers

extension String {
    func truncated(to limit: Int) -> String {
        count <= limit ? self : String(prefix(limit))
    }
}

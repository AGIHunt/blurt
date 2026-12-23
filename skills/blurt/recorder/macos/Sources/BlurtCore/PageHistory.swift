// Back and Forward through a window's pages (MainWindow/MainWindowController.swift), as a browser or System Settings
// keeps them: leaving a page for another makes it the one Back goes to and ends what was ahead; two visits to one page
// in a row are one step; a page that is gone (its feature was turned off, its project removed) is stepped over.
import Foundation

public struct PageHistory<Page: Equatable> {
    private var behind: [Page] = []
    private var ahead: [Page] = []
    public static var limit: Int { 50 }

    public init() {}

    /// `page` is left for another one (not by Back or Forward).
    public mutating func leave(_ page: Page) {
        ahead = []
        push(page, on: &behind)
    }

    /// The page Back goes to, from `now`; nil: none (nothing changed).
    public mutating func back(from now: Page, where ok: (Page) -> Bool = { _ in true }) -> Page? {
        Self.step(from: now, out: &behind, into: &ahead, ok)
    }

    public mutating func forward(from now: Page, where ok: (Page) -> Bool = { _ in true }) -> Page? {
        Self.step(from: now, out: &ahead, into: &behind, ok)
    }

    public func canGoBack(where ok: (Page) -> Bool = { _ in true }) -> Bool { behind.contains(where: ok) }
    public func canGoForward(where ok: (Page) -> Bool = { _ in true }) -> Bool { ahead.contains(where: ok) }

    private func push(_ p: Page, on stack: inout [Page]) {
        if stack.last != p { stack.append(p) }
        if stack.count > Self.limit { stack.removeFirst(stack.count - Self.limit) }
    }

    private static func step(from now: Page, out: inout [Page], into: inout [Page], _ ok: (Page) -> Bool) -> Page? {
        guard let i = out.lastIndex(where: { ok($0) && $0 != now }) else { return nil }
        let to = out[i]
        out.removeSubrange(i...)
        if into.last != now { into.append(now) }
        return to
    }
}

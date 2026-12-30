// The layout at every size it meets: iPads full screen and in every multitasking size, and the iPhone Duo's two displays, open, folded
// and turned. PadLayout is a pure function, so a Duo needn't be at hand: these are its sizes and its fold, from UIKit's own numbers
// where the Duo simulator gave them (docs/design/remote.md §iPad and iPhone Duo).
import BlurtRemoteKit
import XCTest
@testable import BlurtRemote

/// Sizes in points, safe areas as UIKit reports them with the status bar hidden.
enum Rooms {
    struct Room {
        let name: String
        let size: CGSize
        var safe = UIEdgeInsets.zero
        var surround = PadSurround.none
        var islandLeft = true
    }

    // the iPhone Duo, iOS 27.1 simulator (Duo.outer / Duo.inner below). The fold, flat: a line down (or across) the middle
    static let outer = CGSize(width: Duo.outerShort, height: Duo.outerLong)
    static let inner = CGSize(width: Duo.innerLong, height: Duo.innerShort)

    static func fold(_ size: CGSize, active: Bool) -> PadSurround {
        let w = active ? Duo.foldBand : 2
        let across = size.height > size.width
        let f = across ? CGRect(x: 0, y: size.height / 2 - w / 2, width: size.width, height: w)
            : CGRect(x: size.width / 2 - w / 2, y: 0, width: w, height: size.height)
        return PadSurround(fold: f, foldActive: active, occlusions: [])
    }

    static var all: [Room] {
        let o = outer, i = inner, it = CGSize(width: inner.height, height: inner.width)
        return [
            Room(name: "iphone17pro-portrait", size: CGSize(width: 402, height: 874), safe: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
            Room(name: "iphone17pro-landscape", size: CGSize(width: 874, height: 402), safe: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
            Room(name: "duo-outer-portrait", size: o, safe: Duo.outerPortraitSafe, surround: PadSurround(occlusions: Duo.outerCamera(portrait: true, o))),
            Room(name: "duo-outer-landscape", size: CGSize(width: o.height, height: o.width), safe: Duo.outerLandscapeSafe,
                 surround: PadSurround(occlusions: Duo.outerCamera(portrait: false, CGSize(width: o.height, height: o.width))), islandLeft: false),
            Room(name: "duo-inner-open", size: i, safe: Duo.innerSafe, surround: fold(i, active: false)),
            Room(name: "duo-inner-book", size: i, safe: Duo.innerSafe, surround: fold(i, active: true)),
            Room(name: "duo-inner-tall", size: it, safe: Duo.innerSafe, surround: fold(it, active: false)),
            Room(name: "duo-inner-laptop", size: it, safe: Duo.innerSafe, surround: fold(it, active: true)),
            Room(name: "ipad13-landscape", size: CGSize(width: 1376, height: 1032), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad13-portrait", size: CGSize(width: 1032, height: 1376), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad11-landscape", size: CGSize(width: 1210, height: 834), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad11-portrait", size: CGSize(width: 834, height: 1210), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad13-split-half", size: CGSize(width: 683, height: 1032), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad13-split-third", size: CGSize(width: 438, height: 1032), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad13-split-two-thirds", size: CGSize(width: 932, height: 1032), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad11-split-half", size: CGSize(width: 597, height: 834), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad11-portrait-split-half", size: CGSize(width: 412, height: 1210), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "ipad-slide-over", size: CGSize(width: 320, height: 960), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
            Room(name: "stage-manager-wide", size: CGSize(width: 900, height: 600), safe: UIEdgeInsets(top: 32, left: 0, bottom: 0, right: 0)),
            Room(name: "stage-manager-short", size: CGSize(width: 760, height: 460), safe: UIEdgeInsets(top: 32, left: 0, bottom: 0, right: 0)),
            Room(name: "stage-manager-small", size: CGSize(width: 520, height: 600), safe: UIEdgeInsets(top: 32, left: 0, bottom: 0, right: 0)),
        ]
    }
}

final class BigLayoutTests: XCTestCase {
    private func layouts(_ r: Rooms.Room) -> [(String, PadLayout)] {
        [false, true].flatMap { lefty in [true, false].map { open in
            ("\(r.name) \(lefty ? "lefty" : "righty") \(open ? "open" : "away")",
             PadLayout(size: r.size, safe: r.safe, lefty: lefty, islandLeft: r.islandLeft, drawerOpen: open, surround: r.surround))
        } }
    }

    /// What can be touched, as it shows.
    private func visible(_ l: PadLayout) -> [(String, CGRect)] {
        var r: [(String, CGRect)] = [("pad", l.pad), ("talk", l.talk), ("arrow", l.arrowKey)]
        if let t = l.thumbPad { r.append(("thumbPad", t)) }
        for (i, d) in l.dock.enumerated() where l.keysOut || l.mode != .landscape || PadLayout.staysOut(i) { r.append(("dock\(i)", d)) }
        if l.keysOut {
            // the list ignores its middle, where the thumb pad is
            if let s = l.listSplit {
                r.append(("list", CGRect(x: l.list.minX, y: l.list.minY, width: s.at, height: l.list.height)))
                r.append(("list", CGRect(x: l.list.minX + s.at + s.width, y: l.list.minY, width: l.list.width - s.at - s.width, height: l.list.height)))
            } else {
                r.append(("list", l.list))
            }
        }
        if l.keysOut || l.mode == .big { r.append(("strip", l.strip)) }
        for (n, b) in [("apps", l.appsKey), ("settings", l.settingsButton), ("find", l.findButton), ("screen", l.screenButton), ("transfer", l.transferButton),
                       ("keyboard", l.keyboardButton), ("drawer", l.drawerButton)] where !b.isEmpty { r.append((n, b)) }
        return r
    }

    func testEverythingFitsAndNothingOverlapsAtEverySize() {
        for room in Rooms.all {
            for (name, l) in layouts(room) {
                let all = CGRect(origin: .zero, size: room.size)
                let v = visible(l)
                for (n, r) in v {
                    XCTAssertTrue(all.insetBy(dx: -0.5, dy: -0.5).contains(r), "\(name): \(n) \(r) is in view")
                    XCTAssertGreaterThan(r.width, 0, "\(name): \(n)")
                }
                for (i, a) in v.enumerated() {
                    for b in v[(i + 1)...] where a.1.intersection(b.1).width > 0.5 && a.1.intersection(b.1).height > 0.5 {
                        XCTFail("\(name): \(a.0) \(a.1) overlaps \(b.0) \(b.1)")
                    }
                }
                // nothing in the camera's way
                for o in room.surround.occlusions {
                    for (n, r) in v where r.intersects(o) { XCTFail("\(name): \(n) under the camera") }
                }
            }
        }
    }

    func testKeysStayKeySizedAndKeyShaped() {
        for room in Rooms.all {
            for (name, l) in layouts(room) {
                for d in l.dock + [l.talk] {
                    XCTAssertGreaterThanOrEqual(d.height, 44, "\(name): a thumb can hit it")
                    XCTAssertGreaterThanOrEqual(d.width, l.mode == .portrait ? 41.9 : 29.5, "\(name)")
                }
                XCTAssertGreaterThanOrEqual(l.keySize.width, 30, name)
                XCTAssertLessThanOrEqual(l.keySize.width, 90, "\(name): a phone's keys, not stretched")
                XCTAssertLessThanOrEqual(l.keySize.height, PadLayout.wideKeyHeight, name)
                if l.mode == .big, !l.halves.isEmpty {
                    // (what's beside the talk key is as narrow as on a phone: the talk key has the width)
                    for d in l.dock[..<PadLayout.bigSplit] + [l.talk] { XCTAssertLessThanOrEqual(d.height, d.width * PadLayout.wideKeyShape + 0.5, "\(name): key-shaped, ≤ 1.25× its width") }
                    // (plus the taller top row that gives the arrow key 44 pt every way, 2026-11-11)
                    if !room.surround.laptop { XCTAssertLessThanOrEqual(l.drawer.height, 320 + PadLayout.bigStripHeight - PadLayout.stripHeight, "\(name): a phone's keyboard, not a wall") }
                }
                if l.mode == .portrait { XCTAssertLessThanOrEqual(l.drawer.width, PadLayout.blockWidth, "\(name): phone-sized in a wide window") }
            }
        }
    }

    /// The talk key is at least as wide as any key of the pages and the dock, in every window an iPad has, upright and sideways, for either hand.
    func testTheTalkKeyIsTheWidestAtEveryIPadSize() {
        var rooms = Rooms.all.filter { $0.name.hasPrefix("ipad") || $0.name.hasPrefix("stage") }
        let bar = UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)
        // full screen, every iPad there is; and any width a window can be dragged to, at a tall, a middling and a short height
        for (w, h) in [(744, 1133), (768, 1024), (810, 1080), (820, 1180), (834, 1112), (834, 1194), (834, 1210), (1024, 1366), (1032, 1376)] as [(CGFloat, CGFloat)] {
            rooms.append(.init(name: "\(w)×\(h)", size: CGSize(width: w, height: h), safe: bar))
            rooms.append(.init(name: "\(h)×\(w)", size: CGSize(width: h, height: w), safe: bar))
        }
        for w in stride(from: CGFloat(320), through: 1376, by: 4) {
            for h: CGFloat in [1180, 820, 600] { rooms.append(.init(name: "\(w)×\(h)", size: CGSize(width: w, height: h), safe: bar)) }
        }
        var big = 0
        for room in rooms {
            for (name, l) in layouts(room) {
                if l.mode == .big { big += 1 }
                let widest = max(l.keySize.width, l.dock.map(\.width).max()!)
                if l.mode == .landscape {
                    XCTAssertGreaterThanOrEqual(l.talk.width * l.talk.height, l.keySize.width * l.keySize.height - 0.5, name)
                } else {
                    XCTAssertGreaterThanOrEqual(l.talk.width, widest - 0.01, name)
                    XCTAssertGreaterThanOrEqual(l.talk.height, l.keySize.height - 0.01, name)
                }
                XCTAssertGreaterThanOrEqual(l.dock.map(\.width).min()!, l.mode == .portrait ? 41.9 : 27, "\(name): the rest can still be hit")
            }
        }
        XCTAssertGreaterThan(big, 1000, "the iPad's own layout among them")
    }

    func testTheFoldHasNoKeyOnIt() {
        for room in Rooms.all where room.surround.fold != nil {
            for (name, l) in layouts(room) {
                let f = room.surround.fold!
                for (n, r) in visible(l) where n != "pad" && n != "thumbPad" && n != "list" {
                    XCTAssertFalse(r.intersects(f), "\(name): \(n) \(r) straddles the fold \(f)")
                }
                // the list's gap is where the fold runs
                if l.keysOut, let s = l.listSplit, f.height > f.width {
                    XCTAssertLessThanOrEqual(l.list.minX + s.at, f.minX, name)
                    XCTAssertGreaterThanOrEqual(l.list.minX + s.at + s.width, f.maxX, name)
                }
                // the one-finger scroll strip stays on one side of it
                let strip = CGRect(x: l.pad.minX + l.scrollEdge.lowerBound, y: l.pad.minY + (l.scrollEdgeY?.lowerBound ?? 0),
                                   width: l.scrollEdge.upperBound - l.scrollEdge.lowerBound,
                                   height: (l.scrollEdgeY.map { $0.upperBound - $0.lowerBound } ?? l.pad.height))
                XCTAssertFalse(strip.intersects(f), "\(name): the scroll strip \(strip) crosses the fold")
                // words, chips and messages on the stage: clear of it
                XCTAssertFalse(l.hintArea.offsetBy(dx: l.pad.minX, dy: l.pad.minY).intersects(f), "\(name): hints clear of the fold")
            }
        }
    }

    func testBigScreensHaveAThumbAtEachLowerCorner() {
        for room in Rooms.all {
            for (name, l) in layouts(room) where l.mode == .big && l.halves.count == 2 {
                let lefty = name.contains("lefty")
                let w = room.size.width
                // the talk key in the corner by the dominant thumb, the modifiers under the other
                XCTAssertEqual(l.talk.maxY, l.dock.map(\.maxY).max()!, accuracy: 0.5, name)
                if lefty { XCTAssertLessThan(l.talk.minX, 30, name) } else { XCTAssertGreaterThan(l.talk.maxX, w - 30, name) }
                let mods = l.dock[0..<PadLayout.bigSplit]
                for m in mods { XCTAssertEqual(lefty ? m.midX > w / 2 : m.midX < w / 2, true, "\(name): modifiers under the other thumb") }
                // the arrow key has room every way: never at an edge, never in the bottom row
                XCTAssertGreaterThan(l.arrowKey.minX, 60, name)
                XCTAssertLessThan(l.arrowKey.maxX, w - 60, name)
                XCTAssertLessThan(l.arrowKey.maxY, l.dock[0].minY, name)
                // each half within a thumb's sweep of its edge
                for h in l.halves { XCTAssertLessThanOrEqual(h.width, PadLayout.halfWidth, name) }
                XCTAssertNotNil(l.thumbPad, "\(name): a trackpad where the thumbs meet")
                XCTAssertGreaterThanOrEqual(l.thumbPad?.width ?? 0, 100, name)
            }
        }
    }

    func testTheDockNeverMovesWhenTheKeysComeAndGo() {
        for room in Rooms.all {
            for lefty in [false, true] {
                let a = PadLayout(size: room.size, safe: room.safe, lefty: lefty, drawerOpen: true, surround: room.surround)
                let b = PadLayout(size: room.size, safe: room.safe, lefty: lefty, drawerOpen: false, surround: room.surround)
                guard a.mode == .big else { continue }
                XCTAssertEqual(a.dock, b.dock, room.name)
                XCTAssertEqual(a.talk, b.talk, room.name)
                if a.drawerMatters { XCTAssertGreaterThan(b.pad.height, a.pad.height + 150, "\(room.name): put away, the picture has room") }
                else { XCTAssertEqual(a.pad, b.pad, "\(room.name): nothing to put away for") }
            }
        }
    }

    /// The whole picture of a 16:10 screen, as big as it can be, at the stage's size.
    private func picture(_ l: PadLayout, aspect: CGFloat = 1.6) -> CGSize {
        let w = min(l.pad.width, l.pad.height * aspect)
        return CGSize(width: w, height: w / aspect)
    }

    func testThePictureIsLarge() {
        // the Duo open: keys away, a 16:10 screen nearly as wide as the display
        let open = PadLayout(size: Rooms.inner, safe: Duo.innerSafe, lefty: false, drawerOpen: false, surround: Rooms.fold(Rooms.inner, active: false))
        // (0.85 before the arrow key's taller top row took 38 pt of the height, 2026-11-11)
        XCTAssertGreaterThan(picture(open).width, Rooms.inner.width * 0.82)
        // an iPad on its side: under a whole picture there's room for the deck, free
        let ipad = PadLayout(size: CGSize(width: 1376, height: 1032), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0), lefty: false, drawerOpen: false)
        XCTAssertGreaterThan(picture(ipad).width, 1376 - 30)
        // upright, all the keys stay out and the picture is still as wide as the screen
        let tall = PadLayout(size: CGSize(width: 1032, height: 1376), safe: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0), lefty: false)
        XCTAssertFalse(tall.drawerMatters)
        XCTAssertGreaterThan(picture(tall).width, 1032 - 30)
        // laptop: the picture above the fold, the keys and trackpad below
        let laptopSize = CGSize(width: Rooms.inner.height, height: Rooms.inner.width)
        let laptop = PadLayout(size: laptopSize, safe: Duo.innerSafe, lefty: false, surround: Rooms.fold(laptopSize, active: true))
        let fold = Rooms.fold(laptopSize, active: true).fold!
        XCTAssertLessThanOrEqual(laptop.pad.maxY, fold.minY)
        XCTAssertGreaterThanOrEqual(laptop.drawer.minY, fold.maxY)
        XCTAssertGreaterThanOrEqual(laptop.thumbPad?.minY ?? 0, fold.maxY)
        // book: the picture on one page, a phone's remote on the other
        let book = PadLayout(size: Rooms.inner, safe: Duo.innerSafe, lefty: false, surround: Rooms.fold(Rooms.inner, active: true))
        let bf = Rooms.fold(Rooms.inner, active: true).fold!
        XCTAssertLessThanOrEqual(book.pad.maxX, bf.minX)
        XCTAssertGreaterThanOrEqual(book.drawer.minX, bf.maxX)
        XCTAssertGreaterThanOrEqual(book.thumbPad?.minX ?? 0, bf.maxX)
    }

    func testOpeningTheDuoChangesTheKindOfLayoutOnlyOnce() {
        XCTAssertEqual(PadLayout.mode(for: Rooms.outer), .portrait)
        XCTAssertEqual(PadLayout.mode(for: CGSize(width: Rooms.outer.height, height: Rooms.outer.width)), .landscape)
        XCTAssertEqual(PadLayout.mode(for: Rooms.inner), .big)
        XCTAssertEqual(PadLayout.mode(for: CGSize(width: Rooms.inner.height, height: Rooms.inner.width)), .big)
    }

    func testOutputFollowsTheStage() {
        // a wide stage: its width; a tall one: the picture's width at the stage's height, so a zoomed picture is sharp
        XCTAssertEqual(PadLayout.outputPixels(stage: CGSize(width: 1000, height: 500), aspect: 1.6, scale: 2), CGSize(width: 2000, height: 1250))
        XCTAssertEqual(PadLayout.outputPixels(stage: CGSize(width: 400, height: 500), aspect: 1.6, scale: 3), CGSize(width: 2400, height: 1500))
    }

    func testAPageSplitsAroundTheMiddle() {
        let c = KeyList.columns(6, width: 900, gap: 5, split: (at: 236, width: 428))
        XCTAssertEqual(c.count, 6)
        XCTAssertEqual(c[2].upperBound, 236, accuracy: 0.01)
        XCTAssertEqual(c[3].lowerBound, 664, accuracy: 0.01)
        XCTAssertEqual(c[5].upperBound, 900, accuracy: 0.01)
        let ten = KeyList.columns(10, width: 900, gap: 5, split: (at: 236, width: 428))
        XCTAssertEqual(ten[4].upperBound, 236, accuracy: 0.01)
        XCTAssertEqual(ten[5].lowerBound, 664, accuracy: 0.01)
    }
}

/// The upright phone's dock: two rows, the widths with the keys (docs/design/remote.md §Layout).
final class UprightDockTests: XCTestCase {
    override func tearDown() { PadLayout.dockKeys = Deck.dockKeys(Deck.standard.dock) }

    private let phones: [(size: CGSize, safe: UIEdgeInsets)] = [
        (CGSize(width: 402, height: 874), UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
        (CGSize(width: 375, height: 667), .zero), (CGSize(width: 320, height: 568), .zero),
    ]

    private func each(_ check: (String, PadLayout, Bool) -> Void) {
        for p in phones { for lefty in [false, true] { for showing in [false, true] {
            check("\(p.size.width)\(lefty ? " lefty" : "")\(showing ? " picture" : "")", PadLayout(size: p.size, safe: p.safe, lefty: lefty, showing: showing), lefty)
        } } }
    }

    private func gap(_ a: CGRect, _ b: CGRect) -> CGFloat { max(b.minX - a.maxX, a.minX - b.maxX) }

    /// What holds whatever the dock has in it.
    private func sound(_ name: String, _ l: PadLayout, least: CGFloat = 41.9) {
        let keys = l.dock + [l.talk]
        for (i, a) in keys.enumerated() {
            XCTAssertGreaterThanOrEqual(a.width, least, "\(name): \(i)")
            XCTAssertTrue(l.drawer.insetBy(dx: -0.01, dy: -0.01).contains(a), "\(name): \(i)")
            for b in keys[(i + 1)...] { XCTAssertFalse(a.insetBy(dx: 0.01, dy: 0.01).intersects(b), "\(name): \(a) \(b)") }
            XCTAssertGreaterThanOrEqual(a.minY - l.list.maxY, 9.9, "\(name): \(i) clear of the grid")
        }
        for k in l.dock { XCTAssertGreaterThan(l.talk.width * l.talk.height, k.width * k.height, "\(name): the talk key is the largest") }
        for k in l.dock { XCTAssertEqual(k.height, 48, accuracy: 0.01, name) }
        XCTAssertEqual(l.talk.height, 101, accuracy: 0.01, name)
    }

    func testTheSizes() {
        // esc, space, ⌫, ↩, talk
        let want: [CGFloat: [CGFloat]] = [402: [54, 82, 60, 74, 90], 375: [50, 74, 56, 70, 84], 320: [42, 58, 46, 64, 69]]
        for p in phones {
            let l = PadLayout(size: p.size, safe: p.safe, lefty: false), name = "\(p.size.width)"
            for (got, should) in zip(l.dock.suffix(4).map(\.width) + [l.talk.width], want[p.size.width]!) { XCTAssertEqual(got, should, accuracy: 1.2, name) }
        }
    }

    func testTheDockAsItShips() {
        each { name, l, lefty in
            sound(name, l)
            let d = l.dock, esc = d[5], space = d[6], delete = d[7], enter = d[8]
            XCTAssertEqual(gap(delete, enter), 10, accuracy: 0.01, "\(name): a slip from ⌫ sends")
            XCTAssertEqual(gap(enter, l.talk), 5, accuracy: 0.01, name)
            XCTAssertEqual(gap(esc, space), 5, accuracy: 0.01, name)
            XCTAssertEqual(gap(space, delete), 5, accuracy: 0.01, name)
            XCTAssertEqual(lefty ? esc.maxX : esc.minX, lefty ? l.drawer.maxX : l.drawer.minX, accuracy: 0.01, "\(name): esc in the outer corner")
            XCTAssertEqual(lefty ? l.talk.minX : l.talk.maxX, lefty ? l.drawer.minX : l.drawer.maxX, accuracy: 0.01, name)
            if l.drawer.width > 330 { for k in d where k != space { XCTAssertGreaterThan(space.width, k.width, "\(name): space the widest") } }
            XCTAssertEqual(l.list.minY - l.arrowKey.maxY, 5, accuracy: 0.01, name)
            XCTAssertEqual(l.keySize.height, 44, name)
        }
    }

    func testLeftHandedIsItsMirror() {
        for p in phones {
            let r = PadLayout(size: p.size, safe: p.safe, lefty: false), l = PadLayout(size: p.size, safe: p.safe, lefty: true)
            for (a, b) in zip(r.dock + [r.talk], l.dock + [l.talk]) {
                XCTAssertEqual(b.minX, p.size.width - a.maxX, accuracy: 0.01)
                XCTAssertEqual(b.width, a.width, accuracy: 0.01)
                XCTAssertEqual(b.minY, a.minY, accuracy: 0.01)
            }
        }
    }

    /// Every order there can be of the last four and, with them, ⇥: the keys stay where their owner put them, and the widths go with them.
    func testWidthsGoWithTheKeys() {
        let kinds = Deck.dockKeys(Deck.standard.dock)
        func orders(_ k: [PadLayout.DockKey]) -> [[PadLayout.DockKey]] {
            k.count < 2 ? [k] : k.indices.flatMap { i in var r = k; let x = r.remove(at: i); return orders(r).map { [x] + $0 } }
        }
        for five in orders(Array(kinds.suffix(5))) {
            PadLayout.dockKeys = kinds.prefix(4) + five
            each { name, l, _ in
                let name = "\(name) \(five)"
                // (five keys with ↩ among them, on a 320 pt phone: the 10 pt by it takes a point from each)
                sound(name, l, least: l.drawer.width < 330 ? 40.9 : 41.9)
                let d = l.dock, all = PadLayout.dockKeys
                XCTAssertEqual(Set(d.prefix(5).map(\.minY)).count, 1, "\(name): five over four")
                XCTAssertEqual(Set(d.suffix(4).map(\.minY)).count, 1, name)
                let e = all.firstIndex(of: .enter)!, row = e < 5 ? 0..<5 : 5..<9
                for i in row where i != e && all[i] != .space { XCTAssertGreaterThanOrEqual(d[e].width, d[i].width - 0.01, "\(name): ↩ is wide") }
                let near = [e - 1, e + 1].filter { row.contains($0) }
                if let x = near.first(where: { all[$0] == .delete }) { XCTAssertEqual(gap(d[e], d[x]), 10, accuracy: 0.01, name) }
                XCTAssertEqual(near.filter { gap(d[e], d[$0]) > 9.9 }.count, 1, "\(name): one side of ↩")
                if let s = all.suffix(4).firstIndex(of: .space), l.drawer.width > 330 { for i in 5..<9 where i != s { XCTAssertGreaterThan(d[s].width, d[i].width, "\(name): space the widest") } }
            }
        }
    }

    /// Keys that are none of these, and a dock without ↩ or space: nothing left over, nothing too narrow.
    func testADockOfOtherKeys() {
        for last in [[.plain, .plain, .plain, .plain], [.plain, .plain, .delete, .enter], [.space, .plain, .plain, .plain], [.enter, .plain, .plain, .plain]] as [[PadLayout.DockKey]] {
            PadLayout.dockKeys = Array(repeating: .plain, count: 5) + last
            each { name, l, lefty in
                sound("\(name) \(last)", l)
                XCTAssertEqual(lefty ? l.dock[8].minX - l.talk.maxX : l.talk.minX - l.dock[8].maxX, 5, accuracy: 0.01, "\(name) \(last): the row is full")
            }
        }
    }
}

final class HardwareKeysTests: XCTestCase {
    func testKeysGoByPosition() {
        XCTAssertEqual(HardwareKeys.name(hid: 0x04), "A")
        XCTAssertEqual(HardwareKeys.name(hid: 0x1D), "Z")
        XCTAssertEqual(HardwareKeys.name(hid: 0x1E), "1")
        XCTAssertEqual(HardwareKeys.name(hid: 0x27), "0")
        XCTAssertEqual(HardwareKeys.name(hid: 0x28), "Return")
        XCTAssertEqual(HardwareKeys.name(hid: 0x2A), "Delete")
        XCTAssertEqual(HardwareKeys.name(hid: 0x3A), "F1")
        XCTAssertEqual(HardwareKeys.name(hid: 0x45), "F12")
        XCTAssertEqual(HardwareKeys.name(hid: 0x52), "Up")
        XCTAssertEqual(HardwareKeys.name(hid: 0x4C), "ForwardDelete")
        for u in 0x04...0x52 { if let n = HardwareKeys.name(hid: u) { XCTAssertNotNil(RemoteKey.named(n), "0x\(String(u, radix: 16)) → \(n) is a wire name") } }
        XCTAssertNil(HardwareKeys.name(hid: 0xE3), "⌘ is a modifier, not a key")
    }

    func testCommandIsCtrlOnWindowsAndLinux() {
        XCTAssertEqual(HardwareKeys.modifier(hid: 0xE3, host: .mac, command: .control), .command)
        XCTAssertEqual(HardwareKeys.modifier(hid: 0xE3, host: .windows, command: .control), .control, "⌘C copies on Windows")
        XCTAssertEqual(HardwareKeys.modifier(hid: 0xE7, host: .linux, command: .control), .control)
        XCTAssertEqual(HardwareKeys.modifier(hid: 0xE3, host: .windows, command: .system), .command, "or the Windows key, if asked")
        XCTAssertEqual(HardwareKeys.modifier(hid: 0xE0, host: .windows, command: .system), .control, "Control is Ctrl")
        XCTAssertEqual(HardwareKeys.modifier(hid: 0xE2, host: .windows, command: .control), .option, "Option is Alt")
        XCTAssertEqual(HardwareKeys.modifier(hid: 0xE1, host: .linux, command: .control), .shift)
        XCTAssertNil(HardwareKeys.modifier(hid: 0x04, host: .mac, command: .control))
    }

    func testNothingDestructiveRepeats() {
        XCTAssertTrue(HardwareKeys.repeats("Delete", held: []))
        XCTAssertTrue(HardwareKeys.repeats("Left", held: [.shift]))
        XCTAssertFalse(HardwareKeys.repeats("Escape", held: []))
        XCTAssertFalse(HardwareKeys.repeats("Return", held: []))
        XCTAssertFalse(HardwareKeys.repeats("C", held: [.control]))
    }
}

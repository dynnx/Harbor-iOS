#if DEBUG
import CryptoKit
import Foundation

/// `-debugRoute linktest` runs the cases of tests/tv-link-sync.test.ts and tv-link-vault.test.ts in desktop Harbor
/// against the Swift side and prints what failed. Nothing here touches a real store or the network.
@MainActor
enum LinkSelfTest {
    private final class Shelf {
        var held: [String: LinkValue]
        var writes = 0
        init(_ held: [String: LinkValue] = [:]) { self.held = held }
        func line(_ key: String) -> LinkLine {
            LinkLine(key: key, read: { self.held }, write: { changes in
                self.writes += 1
                for (key, value) in changes { self.held[key] = value.isNull ? nil : value }
            })
        }
    }
    private static let start = 1_800_000_000_000.0, day = 86_400_000.0
    private static var failed = 0, passed = 0

    private static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("[LinkTest] FAILED: \(what)") }
    }
    private static func n(_ v: Double) -> LinkValue { .number(v) }
    private static func item(_ at: Double, _ v: LinkValue) -> LinkValue { .object(["at": .number(at), "v": v]) }
    private static func ask(_ items: [String: LinkValue] = [:], _ more: [String: LinkValue] = [:]) -> LinkValue {
        .object(["v": n(1), "items": .object(items)].merging(more) { $1 })
    }

    static func run() async {
        failed = 0; passed = 0
        merging()
        limits()
        asking()
        await exchanging()
        vault()
        check(LinkPlaylist.identity(address: "http://TV.example:8080/", user: "sam") == "tv.example:8080\nsam", "identity of an Xtream list")
        check(LinkPlaylist.identity(address: "http://tv.example:8080/get.php?username=sam&password=pw&type=m3u") == "tv.example:8080\nsam", "identity of its M3U address")
        check(LinkPlaylist.identity(address: "https://lists.example/us.m3u?token=s") == "lists.example\n/us.m3u", "identity of a plain list")
        check(LinkPlaylist.identity(address: "file:///x.m3u") == nil, "a file has no identity")
        check(LinkPlaylist.key("tv.example:8080\nsam") == "5ab00b62d59ee90338cb2bc2", "playlist key as on the Mac")
        check(LinkValue.poster("https://api.ratingposterdb.com/key/imdb/poster/tt1.jpg") == nil, "a rated poster's key stays here")
        check(LinkValue.poster("https://image.tmdb.org/t/p/w342/a.jpg?x=1") == "https://image.tmdb.org/t/p/w342/a.jpg", "a public poster loses its query")
        let tag = LinkSyncTable.episode("tt1:2:5"), anime = LinkSyncTable.episode("kitsu:1376:5")
        check(tag?.season == 2 && tag?.episode == 5 && anime?.season == 1 && anime?.episode == 5 && LinkSyncTable.episode("tt1") == nil, "episodes")
        print("[LinkTest] done: \(passed) passed, \(failed) failed")
    }

    private static func merging() {
        // What was there before adds up.
        var teams = Shelf(["team|NHL|1": .string("Here")]), book = LinkBook(), table = LinkTable([teams.line("team|")])
        var given = LinkSync.answer(.init(book: book, table: table), ask(["team|NBA|2": item(1, .string("There"))]), now: start)
        check(given.status == 200 && Set(teams.held.keys) == ["team|NBA|2", "team|NHL|1"], "both sides add up")
        check(given.body["items"] == .object(["team|NHL|1": item(1, .string("Here"))]), "only what the other side lacks is sent")

        // The newest wins, ties keep this side's own.
        teams = Shelf(["team|A|1": n(1)]); book = LinkBook(); table = LinkTable([teams.line("team|")])
        LinkSync.look(book, table, now: start)
        teams.held["team|A|1"] = n(2)
        LinkSync.look(book, table, now: start + 10)
        check(book.items["team|A|1"] == LinkItem(at: start + 10, v: n(2)), "a change is stamped")
        LinkSync.merge(book, table, ["team|A|1": LinkItem(at: start + 10, v: n(3))], now: start + 20)
        check(teams.held["team|A|1"] == n(2), "the same moment keeps this side's own")
        LinkSync.merge(book, table, ["team|A|1": LinkItem(at: start + 15, v: n(3))], now: start + 20)
        check(teams.held["team|A|1"] == n(3), "newer wins")
        LinkSync.look(book, table, now: start + 30)
        check(book.items["team|A|1"]?.at == start + 15, "taking a value in is not a change")

        // Removals.
        teams.held = [:]
        LinkSync.look(book, table, now: start + 40)
        check(book.items["team|A|1"] == LinkItem(at: start + 40, v: .null), "a removal is noted")
        given = LinkSync.answer(.init(book: book, table: table), ask(["team|A|1": item(1, n(1))]), now: start + 50)
        check(teams.held.isEmpty && given.body["items"]?["team|A|1"] == item(start + 40, .null), "an older copy doesn't bring it back")
        LinkSync.merge(book, table, [:], now: start + 89 * day)
        check(book.items["team|A|1"] != nil, "a removal is kept")
        LinkSync.merge(book, table, [:], now: start + 91 * day)
        check(book.items["team|A|1"] == nil, "and forgotten after 90 days")

        // Unknown values pass through, and a version that knows them takes them up.
        book = LinkBook()
        let deep = LinkValue.object(["deep": .array([n(1), .object(["a": .null])]), "text": .string("é")])
        LinkSync.merge(book, LinkTable([]), ["later|thing": LinkItem(at: 50, v: deep)], now: start)
        given = LinkSync.answer(.init(book: book, table: LinkTable([])), ask(), now: start)
        check(given.body["items"]?["later|thing"] == item(50, deep), "unknown values are passed on")
        var shown = LinkValue.string("own")
        LinkSync.look(book, LinkTable([.one("later|thing", start: .string("own"), read: { shown }, write: { shown = $0 })]), now: start + 10)
        check(shown == deep && book.items["later|thing"]?.at == 50, "a new line takes up what was passed on")

        // A setting is sent once it was changed.
        var on = false
        book = LinkBook(); table = LinkTable([.toggle("pref|x", start: false, read: { on }, write: { on = $0 })])
        LinkSync.look(book, table, now: start)
        check(book.items.isEmpty, "an untouched setting is not sent")
        on = true; LinkSync.look(book, table, now: start + 1)
        on = false; LinkSync.look(book, table, now: start + 2)
        check(book.items["pref|x"] == LinkItem(at: start + 2, v: .bool(false)), "back to how it started counts")

        // A store that isn't ready, and one that keeps a value its own way.
        var ready = false, mode = "paged"
        let favourites = Shelf(["live.fav|a|1": n(1)]), slow = favourites.line("live.fav|")
        book = LinkBook()
        table = LinkTable([LinkLine(key: "live.fav|", read: { ready ? slow.read() : nil }, write: slow.write),
                           .one("mode", start: .string("paged"), read: { .string(mode) }, write: { mode = $0.string == "strip" ? "long" : "paged" })])
        LinkSync.look(book, table, now: start)
        check(book.lines == ["mode"], "a store that can't answer is left for later")
        LinkSync.merge(book, table, ["mode": LinkItem(at: 9, v: .string("strip"))], now: start)
        LinkSync.look(book, table, now: start + 5)
        check(mode == "long" && book.items["mode"] == LinkItem(at: 9, v: .string("strip")), "its own way of keeping it is not a change")
        ready = true; LinkSync.look(book, table, now: start + 6)
        ready = false; LinkSync.look(book, table, now: start + 7)
        check(book.items["live.fav|a|1"]?.v == n(1), "not answering is not a removal")

        // What can't be placed yet is offered again.
        var channels: Set<String> = [], placed: [String: LinkValue] = [:]
        book = LinkBook()
        table = LinkTable([LinkLine(key: "live.fav|", read: { placed }, write: { for (k, v) in $0 where channels.contains(k) { placed[k] = v } }, retry: true)])
        LinkSync.merge(book, table, ["live.fav|a": LinkItem(at: 5, v: n(1))], now: start)
        check(placed.isEmpty, "no place yet")
        channels = ["live.fav|a"]
        LinkSync.look(book, table, now: start + 1)
        check(placed.count == 1 && book.items["live.fav|a"]?.at == 5, "placed once there is one")

        // A book survives being stored.
        let stored = LinkBook(data: book.takeChanges()?.packed.unpacked, now: start + 2)
        check(stored.items == book.items && stored.marks == book.marks && stored.lines == book.lines && book.takeChanges() == nil, "the book is stored once and read back")
    }

    private static func limits() {
        let raw = LinkValue.object(["ok": item(start + day, n(1)), "": item(1, n(1)), String(repeating: "k", count: 301): item(1, n(1)), "line\nbreak": item(1, n(1)), "bare": n(4),
                                    "late": .object(["at": .string("1"), "v": n(1)]), "negative": item(-1, n(1)), "none": .object(["at": n(1)]),
                                    "huge": item(1, .string(String(repeating: "x", count: 65 * 1024)))])
        check(LinkSync.items(raw, now: start) == ["ok": LinkItem(at: start, v: n(1))], "odd items are left out and a clock ahead is held back")
        let empty = LinkSync.Host(book: LinkBook(), table: LinkTable([]))
        func status(_ body: LinkValue) -> Int { LinkSync.answer(empty, body, now: start).status }
        var many: [String: LinkValue] = [:]
        for i in 0...2000 { many["k|\(i)"] = item(1, n(1)) }
        check(status(.object(["items": .object([:])])) == 400 && status(.object(["v": n(1)])) == 400 && status(.null) == 400 && status(ask(many)) == 400, "a bad request is refused")
        many["k|0"] = nil
        let teams = Shelf(["team|A|1": n(1)]), book = LinkBook(), table = LinkTable([teams.line("team|")])
        LinkSync.look(book, table, now: start)
        LinkSync.merge(book, table, LinkSync.items(.object(many), now: start), now: start)
        check(book.items.count == 2000 && book.items["team|A|1"] != nil, "the book stays small and keeps what is used here")
    }

    private static func asking() {
        let watch = Shelf(["watch|tt1|tt1": n(1)]), table = LinkTable([watch.line("watch|")])
        let body = ask(["watch|tt2|tt2": item(5, n(2))], ["stremio": .bool(true)])
        let both = LinkSync.answer(.init(book: LinkBook(), table: table, stremio: true), body, now: start).body
        check(both["items"] == .object([:]) && watch.held.count == 1, "Stremio carries progress when both are signed in")
        let single = LinkSync.answer(.init(book: LinkBook(), table: table), body, now: start).body
        check(single["items"]?.object?.keys.sorted() == ["watch|tt1|tt1"] && watch.held.count == 2, "and only then")

        let teams = Shelf(["team|A|1": n(1), "team|A|2": n(2)]), lists = Shelf(["list|x": n(1)])
        let part = LinkSync.answer(.init(book: LinkBook(), table: LinkTable([teams.line("team|"), lists.line("list|")])),
                                   ask(["list|y": item(3, n(1))], ["only": .array([.string("team|")]),
                                                                   "have": .object(["team|A|1": n(1), "team|A|3": n(9), "theme.art|user:x": n(9), "list|z": n(9)])]), now: start).body
        check(part["items"]?.object?.keys.sorted() == ["team|A|2"] && part["want"] == .array([.string("team|A|3")]) && lists.held["list|y"] == nil, "a part, and what is wanted")

        var art = ["theme.art|a": String(repeating: "A", count: 300_000), "theme.art|b": String(repeating: "B", count: 300_000)]
        let pictures = LinkTable([LinkLine(key: "theme.art|", read: { art.mapValues { .string(String($0.prefix(4))) } },
                                           write: { for (k, v) in $0 { art[k] = v.string } }, load: { art[$0].map(LinkValue.string) })])
        let book = LinkBook()
        let first = LinkSync.answer(.init(book: book, table: pictures), ask(), now: start).body
        check(first["items"]?.object?.keys.sorted() == ["theme.art|a"] && first["more"] == .bool(true), "one picture at a time")
        let next = LinkSync.answer(.init(book: book, table: pictures), ask([:], ["have": .object(["theme.art|a": n(1)])]), now: start).body
        check(next["items"]?.object?.keys.sorted() == ["theme.art|b"] && next["more"] == .bool(false), "then the next")
        check((book.takeChanges()?.count ?? 99_999) < 1000, "pictures stay out of the book")
        let bare = LinkBook()
        LinkSync.merge(bare, LinkTable([]), ["theme.art|c": LinkItem(at: 9, v: .string("C"))], now: start)
        check(bare.items.isEmpty, "and are not kept without a place for them")
    }

    /// The phone's side against two screens, through the bytes that would travel.
    private static func exchanging() async {
        let phone = Shelf(["team|A|1": n(1)]), tv = Shelf(["team|B|2": n(2)]), mac = Shelf(["team|C|3": n(3)])
        let phoneBook = LinkBook(), phoneTable = LinkTable([phone.line("team|")])
        let tvHost = LinkSync.Host(book: LinkBook(), table: LinkTable([tv.line("team|")])), macHost = LinkSync.Host(book: LinkBook(), table: LinkTable([mac.line("team|")]))
        var clock = start, largest = 0
        func sync(_ host: LinkSync.Host, only: [String]? = nil) async {
            _ = try? await LinkSync.exchange(phoneBook, phoneTable, only: only, now: { clock += 1; return clock }) { body in
                largest = max(largest, body.data.count)
                return LinkValue(data: LinkSync.answer(host, LinkValue(data: body.data) ?? .null, now: clock).body.data) ?? .null
            }
        }
        for host in [tvHost, macHost, tvHost] { await sync(host) }
        check(phone.held.count == 3 && tv.held == phone.held && mac.held == phone.held, "three devices end up the same")
        tv.held["team|A|1"] = nil
        clock += 100; LinkSync.look(tvHost.book, tvHost.table, now: clock)
        for host in [macHost, tvHost, macHost] { await sync(host) }
        check(phone.held.count == 2 && mac.held == phone.held && tv.held == phone.held, "a removal reaches the third device")
        let writes = (phone.writes, tv.writes, mac.writes)
        for host in [tvHost, macHost] { await sync(host) }
        check(writes == (phone.writes, tv.writes, mac.writes), "nothing is written when nothing changed")
        for i in 0..<40 { phone.held["team|L|\(i)"] = .string(String(repeating: "x", count: 30_000)) }
        await sync(tvHost)
        check(tv.held == phone.held && largest < LinkSync.bodyMax, "much at once goes in several requests")
    }

    private static func vault() {
        // Sealed by the Mac's code, with keys made for this test only.
        func key(_ text: String) -> LinkVaultBox.Private? { Data(base64Encoded: text).flatMap { try? LinkVaultBox.Private(rawRepresentation: $0) } }
        let screenText = "BOjCxh2Mjr7U8hxMobZ7wVyxaWmWp3Xu7upvAOXsqd0JjLPnHk/WFVHpayzFEl8/W0n57wtoTzhJZWCBGpJvxkE="
        let onceText = "BHlGn3wPxLF2Lw9eu5yREB187/wdY/Lf9ydAdtGO3WWcuobwJUk5j/YdQmqEIb5x4PE5S9TU1loYFmf9VWo0x0M="
        let sealed = LinkValue.object(["nonce": .string("W4YeNk6o1vkSzdLl"), "box": .string("eZAxShDDRcikYUM7xeu+wsq56aYeBrMaKsc966xo")])
        if let phone = key("SLenfc5N5GeNs956jbSDUUTg/uJAANcQ/CFBOLd15U0="), let once = key("TlS8sqBpUpJQfEb9E2Vq0U9S4vIqCgvfkEclCe7wnVE="),
           let screen = LinkVaultBox.publicKey(screenText), let theirOnce = LinkVaultBox.publicKey(onceText) {
            let box = LinkVaultBox(once: once, own: phone, theirOnce: theirOnce, their: screen, token: "made-up-token", phoneOnce: LinkVaultBox.text(once), screenOnce: onceText)
            check(box?.open(.answer, sealed) == Data(#"{"hello":"é"}"#.utf8), "a box sealed on the Mac opens here")
            check(box?.open(.request, sealed) == nil, "an answer can't pass for a request")
            let other = LinkVaultBox(once: once, own: phone, theirOnce: theirOnce, their: screen, token: "other", phoneOnce: LinkVaultBox.text(once), screenOnce: onceText)
            check(other?.open(.answer, sealed) == nil, "another token opens nothing")
        } else { check(false, "the test keys can be read") }

        let phone = LinkVaultBox.Private(), screen = LinkVaultBox.Private(), stranger = LinkVaultBox.Private()
        var clock = Date()
        let desk = LinkVaultDesk(own: { screen }, now: { clock })
        func request(_ own: LinkVaultBox.Private, token: String = "token") -> (LinkValue, LinkVaultBox)? {
            let offered = desk.offer("p"), once = LinkVaultBox.Private()
            guard let theirOnce = LinkVaultBox.publicKey(offered),
                  let box = LinkVaultBox(once: once, own: own, theirOnce: theirOnce, their: screen.publicKey, token: token, phoneOnce: LinkVaultBox.text(once), screenOnce: offered) else { return nil }
            var body = box.seal(.request, LinkValue.string("hello").data)
            body["pub"] = .string(LinkVaultBox.text(once))
            return (.object(body), box)
        }
        func take(_ body: LinkValue?) -> (text: LinkValue, box: LinkVaultBox)? { desk.take("p", phoneKey: LinkVaultBox.text(phone), token: "token", body: body ?? .null) }
        let real = request(phone), opened = take(real?.0)
        check(opened?.text == .string("hello"), "a box opens on the other side")
        check(opened.flatMap { real?.1.open(.answer, .object($0.box.seal(.answer, Data("fine".utf8)))) } == Data("fine".utf8), "and its answer comes back")
        check(take(real?.0) == nil, "played again it opens nothing")
        check(take(request(stranger)?.0) == nil, "a stranger with the token opens nothing")
        check(take(request(phone, token: "other")?.0) == nil, "nor does another token")
        let late = request(phone)?.0
        clock += 121
        check(take(late) == nil, "a box is good for two minutes")

        // The first exchange adds and never replaces, and nothing is given without a yes.
        let here = Shelf(["key|a": .string("mine"), "key|b": .string("only here")]), book = LinkBook(), table = LinkTable([here.line("key|")])
        let sent = ask(["key|a": item(start - 5, .string("theirs")), "key|c": item(1, .string("new")), "other": item(1, n(1))])
        let given = LinkSync.answer(.init(book: book, table: table, secret: true, first: true, gives: false), sent, now: start)
        check(here.held == ["key|a": .string("mine"), "key|b": .string("only here"), "key|c": .string("new")], "the first exchange never replaces a key")
        check(given.body["items"] == .object([:]) && given.body["closed"] == .bool(true) && book.items["other"] == nil, "nothing is given without a yes")
        LinkSync.merge(book, table, ["key|a": LinkItem(at: start + 5, v: .string("theirs"))], now: start + 9)
        check(here.held["key|a"] == .string("theirs"), "a later change wins")
    }
}
#endif

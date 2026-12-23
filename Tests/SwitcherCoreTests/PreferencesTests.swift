import CryptoKit
import Foundation
import Testing
@testable import SwitcherCore

@Suite struct PreferencesTests {
    @Test func settingsFromOlderVersionsCarryOver() throws {
        let old = #"{"accounts":[],"cliAccountID":"","desktopAccountID":"","alerts":{"at80":false,"at95":true,"onReset":false},"hotKey":"optionCommandU"}"#
        let s = try JSONDecoder().decode(AppState.self, from: Data(old.utf8))
        #expect(!s.alerts.firstOn && s.alerts.secondOn && !s.alerts.onReset && s.alerts.first == 80)
        #expect(s[.openMenu]?.label == "⌥⌘U"); #expect(s[.nextCLI] == nil)
        #expect(s.theme == .system && s.updates == .notify && s.asksBeforeClosingDesktop)
        #expect(try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(s)) == s)
    }
    @Test func shortcutsNeedAHeldKey() {
        #expect(Shortcut(keyCode: 8, modifiers: Shortcut.command | Shortcut.shift, key: "C").label == "⇧⌘C")
        #expect(!Shortcut(keyCode: 8, modifiers: 0, key: "C").isUsable); #expect(!Shortcut(keyCode: 8, modifiers: Shortcut.shift, key: "C").isUsable)
        #expect(Shortcut(keyCode: 8, modifiers: Shortcut.control, key: "C").isUsable); #expect(Shortcut(keyCode: 122, modifiers: 0, key: "F1").isUsable)
    }
    @Test func nextAccountGoesRound() {
        var s = AppState(); #expect(s.next(.cli) == nil)
        s.add(.standard(id: "a", name: "A", color: .purple)); #expect(s.next(.cli) == nil)
        s.add(Account(id: "b", name: "B", color: .teal)); s.desktopAccountID = "b"; s.alerts.muted = ["b"]
        #expect(s.next(.cli)?.id == "b"); #expect(s.next(.desktop)?.id == "a")
        s.remove("b"); #expect(s.alerts.muted.isEmpty)
    }
}

@Suite struct ReleaseTests {
    func answer(tag: String = "v1.2.0", digest: String? = "sha256:" + String(repeating: "A", count: 64), draft: Bool = false, name: String = "App-1.2.0.zip", size: Int = 3) -> Data {
        let d = digest.map { "\"\($0)\"" } ?? "null"
        return Data("""
        {"tag_name":"\(tag)","body":"New","html_url":"https://github.com/a/b","draft":\(draft),"prerelease":false,
         "assets":[{"name":"notes.txt","size":1,"browser_download_url":"https://github.com/n"},{"name":"\(name)","size":\(size),"digest":\(d),"browser_download_url":"https://github.com/d.zip"}]}
        """.utf8)
    }
    @Test func readsTheNewestVersion() throws {
        let r = try Release.parse(answer())
        #expect(r.version == "1.2.0"); #expect(r.zip.absoluteString == "https://github.com/d.zip"); #expect(r.sha256 == String(repeating: "a", count: 64))
    }
    @Test func refusesWhatItCannotCheck() {
        for bad in [answer(digest: nil), answer(digest: "md5:1"), answer(draft: true), answer(name: "App.dmg"), answer(tag: "nightly"), answer(size: 0), answer(size: Release.largest + 1), Data("<html>".utf8)] {
            #expect(throws: ToolError.self) { try Release.parse(bad) }
        }
    }
    @Test func comparesNumbersNotText() throws {
        let r = try Release.parse(answer(tag: "0.10.0"))
        #expect(r.isNewer(than: "0.9.9")); #expect(!r.isNewer(than: "0.10")); #expect(!r.isNewer(than: "0.10.1")); #expect(!r.isNewer(than: "1.0"))
    }
    @Test func aChangedFileDoesNotMatch() throws {
        let s = try Sandbox(); try s.write("f", "abc")
        let hash = SHA256.hash(data: Data("abc".utf8)).map { String(format: "%02x", $0) }.joined()
        let r = try Release.parse(answer(digest: "sha256:" + hash))
        #expect(try r.matches(s.home.appending(path: "f")))
        try s.write("f", "abd"); #expect(try !r.matches(s.home.appending(path: "f")))
    }
}

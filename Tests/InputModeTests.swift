import Testing
import CadenceCore

@Suite struct InputModeTests {
    @Test func testToggleAlternates() {
        var mode = InputMode.english
        mode.toggle()
        #expect(mode == .chinese)
        mode.toggle()
        #expect(mode == .english)
    }

    @Test func testAnnouncementsAndBadgesNameTheMode() {
        #expect(InputMode.chinese.announcement == "中  Pinyin")
        #expect(InputMode.english.announcement == "EN  English")
        #expect(InputMode.chinese.shortBadge == "中")
        #expect(InputMode.english.shortBadge == "EN")
    }
}

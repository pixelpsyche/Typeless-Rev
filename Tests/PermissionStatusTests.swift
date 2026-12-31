import Testing
import CadenceCore

@Suite struct PermissionStatusTests {
    @Test func testTitlesNameThePermissionAndItsState() {
        #expect(PermissionStatus.allowed.menuTitle("Microphone") == "Microphone: Allowed")
        #expect(PermissionStatus.denied.menuTitle("Microphone") == "Microphone: Off")
        #expect(PermissionStatus.notDetermined.menuTitle("Microphone") == "Microphone: Not Asked Yet")
        #expect(PermissionStatus.restricted.menuTitle("Microphone") == "Microphone: Restricted")
    }

    @Test func testOnlyAskingOrDeniedHasAnAction() {
        #expect(PermissionStatus.notDetermined.actionTitle != nil)
        #expect(PermissionStatus.denied.actionTitle != nil)
        #expect(PermissionStatus.allowed.actionTitle == nil)
        #expect(PermissionStatus.restricted.actionTitle == nil)
    }
}

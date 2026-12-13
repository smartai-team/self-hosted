#if targetEnvironment(macCatalyst)
import XCTest
@testable import Smart_AI_Teams

final class SATMacCredentialTests: XCTestCase {
    @MainActor
    func testSessionCredentialRoundTrip() throws {
        let service = "com.smartaiteam.mac-tests." + UUID().uuidString
        defer { SessionCredentialStore.delete(key: "fixture", service: service) }
        try SessionCredentialStore.save(key: "fixture", value: "local-test-value", service: service)
        XCTAssertEqual(SessionCredentialStore.load(key: "fixture", service: service), "local-test-value")
        SessionCredentialStore.delete(key: "fixture", service: service)
        XCTAssertNil(SessionCredentialStore.load(key: "fixture", service: service))
    }
    func testGoogleCallbackMatchesTheExpectedAuthDestination() {
        XCTAssertEqual(NativeAuthService.macGoogleCallbackToken(URL(string: "smartaiteam://auth?token=fixture")!), "fixture")
        for raw in ["https://auth?token=x", "smartaiteam://connector-oauth?token=x", "smartaiteam://auth?token=", "smartaiteam://auth?token=x&token=y", "smartaiteam://auth/other?token=x"] {
            XCTAssertNil(NativeAuthService.macGoogleCallbackToken(URL(string: raw)!))
        }
    }

    #if SAT_LOCAL_MAC
    @MainActor
    func testSignOutDropsCredentialsForEveryWorkspace() async throws {
        let session = AppSession()
        try session.storeControlPlaneToken("local-fixture")
        for service in ["first-test-workspace", "second-test-workspace"] {
            try SessionCredentialStore.save(key: "fixture", value: "local-test-value", service: service)
        }
        await session.signOut()
        for service in ["first-test-workspace", "second-test-workspace"] {
            XCTAssertNil(SessionCredentialStore.load(key: "fixture", service: service))
        }
    }
    #endif
}
#endif

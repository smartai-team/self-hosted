import XCTest
import SwiftUI
import Observation
@testable import Smart_AI_Teams

@MainActor
final class SATAppLockTests: XCTestCase {
    private var suites: [String] = []
    override func tearDown() {
        for name in suites { UserDefaults.standard.removePersistentDomain(forName: name) }
        suites = []; super.tearDown()
    }
    private func defaults(lockEnabled: Bool? = true) -> UserDefaults {
        let name = "SATAppLockTests." + UUID().uuidString; suites.append(name)
        let prefs = UserDefaults(suiteName: name)!
        if let lockEnabled { prefs.set(lockEnabled, forKey: AppConfig.biometricLockDefaultsKey) }
        return prefs
    }
    private func session(_ prefs: UserDefaults) -> AppSession {
        let session = AppSession(appLockDefaults: prefs)
        session.cpToken = "local-test-fixture"; session.phase = .active
        return session
    }
    func testUnsetLockStaysOffThroughRestoreAndForeground() {
        let prefs = defaults(lockEnabled: nil)
        XCTAssertFalse(SATBiometricLock.isEnabled(in: prefs))
        let state = session(prefs)
        state.beginSessionRestore(token: "restored-fixture")
        XCTAssertFalse(state.isBiometricLocked)
        state.phase = .active
        let start = ContinuousClock.now
        state.lockForBackgroundIfNeeded(at: start)
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(7200)))
        XCTAssertFalse(state.isBiometricLocked)
        XCTAssertNil(prefs.object(forKey: AppConfig.biometricLockDefaultsKey))
    }

    func testDefaultAndAllFourPersistedOptions() {
        let prefs = defaults()
        XCTAssertEqual(SATAppLockTimeout.stored(in: prefs), .after30Minutes)
        XCTAssertEqual(SATAppLockTimeout.allCases.map(\.rawValue), [0, 900, 1800, 3600])
        XCTAssertEqual(SATAppLockTimeout.allCases.map(\.label), ["Always", "After 15 minutes", "After 30 minutes", "After 1 hour"])
        for option in SATAppLockTimeout.allCases {
            prefs.set(option.rawValue, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
            XCTAssertEqual(SATAppLockTimeout.stored(in: prefs), option)
        }
    }
    func testMalformedStoredTimeoutFailsClosed() {
        let prefs = defaults(); prefs.set(55, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
        XCTAssertEqual(SATAppLockTimeout.stored(in: prefs), .always)
    }
    func testExistingEnabledUserGetsThirtyMinuteGraceWithoutChangingEnableSetting() {
        let prefs = defaults(); prefs.set(true, forKey: AppConfig.biometricLockDefaultsKey)
        let state = session(prefs); let start = ContinuousClock.now
        state.lockForBackgroundIfNeeded(at: start)
        XCTAssertFalse(state.isBiometricLocked)
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(1799)))
        XCTAssertFalse(state.isBiometricLocked)
        XCTAssertTrue(SATBiometricLock.isEnabled(in: prefs))
    }
    func testTimedPoliciesLockExactlyAtDeadlineAndNotBefore() {
        for option in SATAppLockTimeout.allCases where option != .always {
            let prefs = defaults(); prefs.set(option.rawValue, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
            let start = ContinuousClock.now
            let early = session(prefs); early.lockForBackgroundIfNeeded(at: start)
            early.checkAppLockOnForeground(at: start.advanced(by: .seconds(option.rawValue - 1)))
            XCTAssertFalse(early.isBiometricLocked, option.label)
            let due = session(prefs); due.lockForBackgroundIfNeeded(at: start)
            due.checkAppLockOnForeground(at: start.advanced(by: .seconds(option.rawValue)))
            XCTAssertTrue(due.isBiometricLocked, option.label)
        }
    }
    #if targetEnvironment(macCatalyst)
    func testMacFocusChangeStartsGraceAndPreservesSystemUnlockPrompt() {
        let prefs = defaults()
        prefs.set(900, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
        let state = session(prefs)
        let now = ContinuousClock.now
        state.lockOnMacDeactivation(at: now)
        state.checkAppLockOnForeground(at: now.advanced(by: .seconds(901)))
        XCTAssertTrue(state.isBiometricLocked)
        let id = state.beginBiometricUnlock()!
        state.lockOnMacDeactivation()
        XCTAssertTrue(state.completeBiometricUnlock(id))
        prefs.set(0, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
        state.lockOnMacDeactivation()
        XCTAssertTrue(state.isBiometricLocked)
    }
    #endif

    func testAlwaysLocksOnBackgroundAndForegroundDoesNotUndoIt() {
        let prefs = defaults(); prefs.set(0, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
        let state = session(prefs); let start = ContinuousClock.now
        state.lockForBackgroundIfNeeded(at: start); XCTAssertTrue(state.isBiometricLocked)
        state.checkAppLockOnForeground(at: start); XCTAssertTrue(state.isBiometricLocked)
    }
    func testDuplicateBackgroundDoesNotExtendDeadline() {
        let state = session(defaults()); let start = ContinuousClock.now
        state.lockForBackgroundIfNeeded(at: start)
        state.lockForBackgroundIfNeeded(at: start.advanced(by: .seconds(900)))
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(1800)))
        XCTAssertTrue(state.isBiometricLocked)
    }
    func testEachQuickReturnStartsANewGracePeriodOnNextDeparture() {
        let state = session(defaults()); let start = ContinuousClock.now
        state.lockForBackgroundIfNeeded(at: start)
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(1799)))
        state.lockForBackgroundIfNeeded(at: start.advanced(by: .seconds(1800)))
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(3599)))
        XCTAssertFalse(state.isBiometricLocked)
    }
    func testDisabledSignedOutLoadingAndDemoDoNotLock() {
        let prefs = defaults(); prefs.set(false, forKey: AppConfig.biometricLockDefaultsKey)
        let disabled = session(prefs); let signedOut = session(defaults()); signedOut.cpToken = nil
        let demo = session(defaults()); demo.usePreviewData = true
        for state in [disabled, signedOut, demo] {
            let start = ContinuousClock.now; state.lockForBackgroundIfNeeded(at: start)
            state.checkAppLockOnForeground(at: start.advanced(by: .seconds(4000)))
            state.lockIfEligibleAfterRestore(); XCTAssertFalse(state.isBiometricLocked)
        }
    }
    func testFreshRestoreAlwaysLocksAndSuccessfulUnlockResetsGrace() {
        let state = session(defaults()); state.lockIfEligibleAfterRestore(); XCTAssertTrue(state.isBiometricLocked)
        XCTAssertTrue(state.completeBiometricUnlock(state.beginBiometricUnlock()!)); XCTAssertFalse(state.isBiometricLocked)
        let start = ContinuousClock.now; state.lockForBackgroundIfNeeded(at: start)
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(10)))
        XCTAssertFalse(state.isBiometricLocked)
    }
    func testAlreadyLockedStateIsNotUnlockedByShortReturnOrTimeoutChange() {
        let prefs = defaults(); let state = session(prefs); let start = ContinuousClock.now
        state.lockIfEligibleAfterRestore(); state.lockForBackgroundIfNeeded(at: start)
        prefs.set(3600, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(1)))
        XCTAssertTrue(state.isBiometricLocked)
    }
    func testDisablingClearsLockAndPreservesSelectedTimeoutForReenable() {
        let prefs = defaults(); prefs.set(900, forKey: AppConfig.biometricLockTimeoutDefaultsKey)
        let state = session(prefs); state.lockIfEligibleAfterRestore()
        state.appLockSettingsChanged(enabled: false)
        XCTAssertFalse(state.isBiometricLocked); XCTAssertFalse(SATBiometricLock.isEnabled(in: prefs))
        state.appLockSettingsChanged(enabled: true)
        XCTAssertEqual(SATAppLockTimeout.stored(in: prefs), .after15Minutes)
    }
    func testNegativeElapsedFailsClosedAndSpuriousForegroundDoesNotLock() {
        let state = session(defaults()); let start = ContinuousClock.now
        state.checkAppLockOnForeground(at: start); XCTAssertFalse(state.isBiometricLocked)
        state.lockForBackgroundIfNeeded(at: start)
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(-1))); XCTAssertTrue(state.isBiometricLocked)
    }
    func testColdRestoreIsLockedBeforeAsyncAccountOrReconnectWork() {
        let state = session(defaults())
        state.beginSessionRestore(token: "restored-fixture")
        XCTAssertEqual(state.phase, .loading)
        XCTAssertTrue(state.isBiometricLocked)
        // Reconnect may publish active before its later notification/push awaits.
        state.phase = .active
        XCTAssertTrue(state.isBiometricLocked)
        state.beginSessionRestore(token: nil)
        XCTAssertEqual(state.phase, .signedOut); XCTAssertFalse(state.isBiometricLocked)
    }
    func testStaleBiometricSuccessCannotClearNewBackgroundDeadline() {
        let state = session(defaults()); state.lockIfEligibleAfterRestore()
        let attempt = state.beginBiometricUnlock()!
        let start = ContinuousClock.now; state.lockForBackgroundIfNeeded(at: start)
        XCTAssertFalse(state.completeBiometricUnlock(attempt)); XCTAssertTrue(state.isBiometricLocked)
        state.checkAppLockOnForeground(at: start.advanced(by: .seconds(1800)))
        XCTAssertTrue(state.isBiometricLocked)
        let current = state.beginBiometricUnlock()!
        XCTAssertTrue(state.completeBiometricUnlock(current)); XCTAssertFalse(state.isBiometricLocked)
    }
    func testCanceledSupersededAndOtherAccountBiometricSuccessesAreRejected() {
        let state = session(defaults()); state.lockIfEligibleAfterRestore()
        let canceled = state.beginBiometricUnlock()!; state.cancelBiometricUnlock(canceled)
        XCTAssertFalse(state.completeBiometricUnlock(canceled))
        let old = state.beginBiometricUnlock()!; let new = state.beginBiometricUnlock()!
        XCTAssertFalse(state.completeBiometricUnlock(old))
        state.cpToken = "another-account-fixture"
        XCTAssertFalse(state.completeBiometricUnlock(new)); XCTAssertTrue(state.isBiometricLocked)
    }
    func testUnlockDuringRestoreStillCountsBackgroundTimeAcrossLoadingAndActive() {
        for activeBeforeReturn in [false, true] {
            let state = session(defaults()); state.beginSessionRestore(token: "restoring-fixture")
            XCTAssertTrue(state.completeBiometricUnlock(state.beginBiometricUnlock()!))
            let start = ContinuousClock.now; state.lockForBackgroundIfNeeded(at: start)
            if activeBeforeReturn { state.phase = .active }
            state.checkAppLockOnForeground(at: start.advanced(by: .seconds(1800)))
            state.phase = .active; XCTAssertTrue(state.isBiometricLocked)
        }
    }
    func testProtectedPopupUsesItsOriginWindowWhenTheGateOwnsFocus() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let original = scene.windows.first(where: \.isKeyWindow)
        let state = session(defaults()); let theme = SATTheme(); let fixture = AppLockPopupFixture()
        let main = UIWindow(windowScene: scene)
        let root = UIHostingController(rootView: AppLockPopupHost(fixture: fixture).environment(state).environment(\.satTheme, theme))
        main.rootViewController = root; main.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(40))
        let anchor = SATAppLockGate.Anchor(); root.view.addSubview(anchor)
        let oldWindows = Set(scene.windows.map(ObjectIdentifier.init))
        state.lockIfEligibleAfterRestore()
        anchor.update(locked: true, concealed: false, session: state, theme: theme)
        let gate = try XCTUnwrap(scene.windows.first { !oldWindows.contains(ObjectIdentifier($0)) && !$0.isHidden })
        defer { anchor.removeGate(); main.isHidden = true; original?.makeKeyAndVisible() }
        fixture.presented = true
        for _ in 0..<100 {
            if root.presentedViewController != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(root.presentedViewController, "The actual branded popup should stay in its originating protected window")
        XCTAssertNil(gate.rootViewController?.presentedViewController)
        XCTAssertTrue(gate.isKeyWindow); XCTAssertFalse(main.isUserInteractionEnabled)
        XCTAssertTrue(main.accessibilityElementsHidden)
        fixture.presented = false
        try await Task.sleep(for: .milliseconds(250))
    }
    func testGateKeepsInputAuthorityWhenModalFinishesPresenting() async throws {
        for locked in [false, true] {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            let original = scene.windows.first(where: \.isKeyWindow)
            let main = UIWindow(windowScene: scene)
            let controller = UIViewController(); main.rootViewController = controller
            main.makeKeyAndVisible()
            let anchor = SATAppLockGate.Anchor(); controller.view.addSubview(anchor)
            let started = expectation(description: "Held modal transition started")
            let completed = expectation(description: "Held modal transition finished")
            let transition = AppLockHeldPresentation { started.fulfill() }
            defer {
                transition.finish()
                anchor.removeGate(); main.isHidden = true; original?.makeKeyAndVisible()
            }
            let modal = AppLockEditorFixture()
            let field = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
            field.text = "Unsaved founder draft"; modal.view.addSubview(field)
            modal.modalPresentationStyle = .custom; modal.transitioningDelegate = transition
            var presentationCompleted = false
            controller.present(modal, animated: true) {
                presentationCompleted = true
                // Match an editor requesting focus as it appears, after the gate took authority.
                field.becomeFirstResponder()
                completed.fulfill()
            }
            await fulfillment(of: [started], timeout: 2)
            XCTAssertFalse(presentationCompleted)
            let oldWindows = Set(scene.windows.map(ObjectIdentifier.init))
            let state = session(defaults()); let theme = SATTheme()
            anchor.update(locked: locked, concealed: !locked, session: state, theme: theme)
            let gate = try XCTUnwrap(scene.windows.first { !oldWindows.contains(ObjectIdentifier($0)) && !$0.isHidden })
            XCTAssertTrue(gate.isKeyWindow)
            transition.finish()
            await fulfillment(of: [completed], timeout: 2)
            XCTAssertTrue(presentationCompleted)
            XCTAssertTrue(modal.view.window === main)
            XCTAssertTrue(controller.presentedViewController === modal)
            // A non-key window may have a first responder; authority must remain with the gate.
            XCTAssertTrue(gate.isKeyWindow); XCTAssertFalse(main.isKeyWindow)
            XCTAssertFalse(main.isUserInteractionEnabled); XCTAssertTrue(main.accessibilityElementsHidden)
            XCTAssertFalse(UIApplication.shared.sendAction(#selector(AppLockEditorFixture.submitFromKeyboard(_:)), to: nil, from: nil, for: nil))
            XCTAssertEqual(modal.submissions, 0); XCTAssertEqual(field.text, "Unsaved founder draft")
            anchor.update(locked: false, concealed: false, session: state, theme: theme)
            XCTAssertTrue(gate.isHidden); XCTAssertTrue(main.isKeyWindow)
            XCTAssertTrue(main.isUserInteractionEnabled); XCTAssertFalse(main.accessibilityElementsHidden)
            XCTAssertTrue(field.becomeFirstResponder())
            XCTAssertTrue(UIApplication.shared.sendAction(#selector(AppLockEditorFixture.submitFromKeyboard(_:)), to: nil, from: nil, for: nil))
            XCTAssertEqual(modal.submissions, 1); XCTAssertEqual(field.text, "Unsaved founder draft")
        }
    }

    func testPrivacyAndLockGateIsolateModalEditorAndRestoreDraftAndFocus() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let original = scene.windows.first(where: \.isKeyWindow)
        let main = UIWindow(windowScene: scene); let controller = UIViewController(); main.rootViewController = controller
        main.makeKeyAndVisible()
        let anchor = SATAppLockGate.Anchor(); controller.view.addSubview(anchor)
        defer { anchor.removeGate(); main.isHidden = true; original?.makeKeyAndVisible() }
        let modal = AppLockEditorFixture()
        #if targetEnvironment(macCatalyst)
        // Keep this UIKit editor in the fixture's window. Catalyst adapts an
        // automatic presentation into an AppKit sheet owned by the host scene.
        modal.modalPresentationStyle = .overFullScreen
        #endif
        let field = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
        field.text = "Unsaved founder draft"; modal.view.addSubview(field)
        // A task yield does not finish UIKit presentation or attach the editor to its window.
        let presented = expectation(description: "Editor presentation completed")
        controller.present(modal, animated: false) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 2)
        XCTAssertTrue(try XCTUnwrap(modal.view.window) === main)
        XCTAssertFalse(modal.isBeingPresented)
        XCTAssertTrue(field.becomeFirstResponder())
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertTrue(UIApplication.shared.sendAction(#selector(AppLockEditorFixture.submitFromKeyboard(_:)), to: nil, from: nil, for: nil))
        XCTAssertEqual(modal.submissions, 1)
        let oldWindows = Set(scene.windows.map(ObjectIdentifier.init))
        let state = session(defaults()); let theme = SATTheme()
        anchor.update(locked: false, concealed: true, session: state, theme: theme)
        try await Task.sleep(for: .milliseconds(30))
        let gate = try XCTUnwrap(scene.windows.first { !oldWindows.contains(ObjectIdentifier($0)) && !$0.isHidden })
        XCTAssertGreaterThan(gate.windowLevel, main.windowLevel)
        XCTAssertFalse(main.isKeyWindow); XCTAssertTrue(gate.isKeyWindow)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertTrue(main.accessibilityElementsHidden); XCTAssertFalse(main.isUserInteractionEnabled)
        XCTAssertTrue(gate.rootViewController!.view.accessibilityViewIsModal)
        XCTAssertFalse(UIApplication.shared.sendAction(#selector(AppLockEditorFixture.submitFromKeyboard(_:)), to: nil, from: nil, for: nil))
        XCTAssertEqual(modal.submissions, 1)
        XCTAssertTrue(controller.presentedViewController === modal)
        anchor.update(locked: true, concealed: false, session: state, theme: theme)
        XCTAssertFalse(gate.isHidden); XCTAssertTrue(controller.presentedViewController === modal)
        XCTAssertFalse(field.isFirstResponder); XCTAssertEqual(field.text, "Unsaved founder draft")
        anchor.update(locked: false, concealed: false, session: state, theme: theme)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(gate.isHidden); XCTAssertTrue(controller.presentedViewController === modal)
        XCTAssertTrue(main.isKeyWindow); XCTAssertTrue(field.isFirstResponder)
        XCTAssertFalse(main.accessibilityElementsHidden); XCTAssertTrue(main.isUserInteractionEnabled)
        XCTAssertEqual(field.text, "Unsaved founder draft")
        XCTAssertTrue(UIApplication.shared.sendAction(#selector(AppLockEditorFixture.submitFromKeyboard(_:)), to: nil, from: nil, for: nil))
        XCTAssertEqual(modal.submissions, 2)
        anchor.removeGate(); XCTAssertNil(gate.rootViewController)
    }
}

@MainActor
private final class AppLockEditorFixture: UIViewController {
    var submissions = 0
    deinit {}
    @objc func submitFromKeyboard(_ sender: Any?) { submissions += 1 }
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(submitFromKeyboard(_:)))]
    }
}

@MainActor @Observable
private final class AppLockPopupFixture {
    var presented = false
    deinit {}
}
private struct AppLockPopupHost: View {
    @Bindable var fixture: AppLockPopupFixture
    var body: some View {
        Text("Protected workspace")
            .satPopupAlert(isPresented: $fixture.presented, title: "Protected action", actions: [.init(title: "Cancel", role: .cancel, handler: {})])
    }
}

@MainActor
private final class AppLockHeldPresentation: NSObject, UIViewControllerTransitioningDelegate, UIViewControllerAnimatedTransitioning {
    private var context: (any UIViewControllerContextTransitioning)?
    private let started: () -> Void
    init(started: @escaping () -> Void) { self.started = started }
    deinit {}
    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? { self }
    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0 }
    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        context = transitionContext
        if let view = transitionContext.view(forKey: .to), let controller = transitionContext.viewController(forKey: .to) {
            view.frame = transitionContext.finalFrame(for: controller)
            transitionContext.containerView.addSubview(view)
        }
        started()
    }
    func finish() {
        let pending = context; context = nil
        pending?.completeTransition(true)
    }
}

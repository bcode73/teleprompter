import CoreImage
import StoreKitTest
import SwiftData
import SwiftUI
import XCTest
import TeleprompterCore
@testable import Teleprompter

/// Opens real app screens for App Store screenshots.
///
/// Runs only from .github/workflows/screenshots.yml, which sets
/// STORE_SCREENSHOT_DIR. For each screen the test writes `<name>.ready` to
/// that folder and waits; the workflow takes the simulator's screenshot
/// (with a clean status bar) and saves `<name>.png`, then the test moves on.
/// Screens that need a camera can't be shown in the simulator, so they are
/// not here.
@MainActor
final class StoreScreenshotTests: XCTestCase {
    private var folder: URL!
    private var session: SKTestSession!
    private var window: UIWindow?

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["STORE_SCREENSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Store screenshots are taken by the screenshots workflow only.")
        }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let configuration = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Config/Lumacue.storekit")
        session = try SKTestSession(contentsOf: configuration)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        ScreenshotCameraFeed.image = nil
        session?.clearTransactions()
        session = nil
    }

    func testCaptureStoreScreens() async throws {
        let services = AppServices()
        let scripts = addScripts(to: services.modelContainer.mainContext)
        let featured = scripts[0]

        // The default looks shown on Home and in the Looks screen.
        services.preferences.preferences.photo.look = LookSelection(source: .preset("cinematic.goldenHour"))
        services.preferences.preferences.look = LookSelection(source: .preset("cinematic.warm"))

        try await capture("01-studio", wait: 3, services: services) {
            RootView(storageWarning: nil)
        }

        var looksPath = NavigationPath()
        looksPath.append(StudioRoute.looks)
        // The simulator draws look thumbnails slowly.
        try await capture("02-looks", wait: 25, services: services) {
            RootView(storageWarning: nil, studioPath: looksPath)
        }

        try await capture("03-scripts", wait: 3, services: services) {
            RootView(storageWarning: nil, initialTab: .prompter)
        }

        try await capture("04-script-editor", wait: 3, services: services) {
            RootView(storageWarning: nil, initialTab: .prompter, prompterPath: [.editor(featured)])
        }

        try await capture("05-prompter-setup", wait: 3, services: services) {
            RootView(storageWarning: nil, initialTab: .prompter, prompterPath: [.setup(featured)])
        }

        try await capture("06-settings", wait: 3, services: services) {
            RootView(storageWarning: nil, initialTab: .settings)
        }

        // The cameras, with a photo in place of the simulator's missing
        // camera, drawn through the real look.
        services.preferences.preferences.photo.look = LookSelection(source: .preset("cinematic.goldenHour"))
        ScreenshotCameraFeed.image = try scene("street")
        let photoCamera = PhotoCameraModel(
            preferences: services.preferences,
            library: services.photos,
            permissions: services.permissions,
            entitlements: services.entitlements,
            looks: services.looks
        )
        try await capture("07-photo-camera", wait: 5, services: services) {
            PhotoCameraView(model: photoCamera)
        }
        await photoCamera.shutdown()

        services.preferences.preferences.look = LookSelection(source: .preset("cinematic.warm"))
        ScreenshotCameraFeed.image = try scene("studio")
        let studio = StudioViewModel(
            text: featured.content,
            scriptTitle: featured.displayTitle,
            mode: .recordVideo,
            preferences: services.preferences,
            library: services.recordings,
            permissions: services.permissions,
            entitlements: services.entitlements,
            looks: services.looks
        )
        try await capture("08-prompter-recording", wait: 5, services: services) {
            RecordingStudioView(model: studio)
        }
        await studio.shutdown()
        ScreenshotCameraFeed.image = nil

        // The Pro screen, once per plan, for each purchase's review screenshot.
        services.entitlements.showAsAppStoreBuild()
        await services.purchases.loadProducts()
        XCTAssertEqual(services.purchases.availability, .loaded)
        for (plan, name) in [(ProProduct.annual, "iap-annual"), (.monthly, "iap-monthly"), (.lifetime, "iap-lifetime")] {
            try await capture(name, wait: 3, services: services) {
                PaywallView(initialPlan: plan)
            }
        }
    }

    // MARK: - Content

    /// A photo from docs/screenshot-scenes (see docs/IMAGE_CREDITS.md).
    private func scene(_ name: String) throws -> CIImage {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/screenshot-scenes/\(name).jpg")
        let image = try XCTUnwrap(CIImage(contentsOf: url, options: [.applyOrientationProperty: true]), "Missing \(url.path)")
        let scale = min(1, 2400 / max(image.extent.width, image.extent.height))
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    /// Scripts a creator might keep, so the prompter screens show real text.
    private func addScripts(to context: ModelContext) -> [Script] {
        SampleContent.seedIfNeeded(in: context)
        let samples: [(String, String)] = [
            ("Cafe opening reel", """
            We open on Saturday at eight, and the first hundred cups are on us.

            I've spent the last six months turning this old print shop into the cafe I always wanted on this street. The beans come from a farm in Jos that we visited in March, and we roast them here, every morning, in the back room you can see behind me.

            Come early, bring a friend, and tell me what you think of the house blend. If you hate it, I want to know that too.
            """),
            ("Headphones review", """
            I've worn these every day for three weeks, on the train, at my desk and on two long flights, so here's what I actually think.

            The noise cancelling is the best I've used at this price. Calls are fine indoors and a bit thin outside. Battery lasted the whole Lagos to London flight with some left over.

            The one thing I'd change is the case. It's huge.
            """),
            ("Weekly update for the team", """
            Quick update before Monday. The new menu photos are done and they look great, thanks to Tolu for staying late on Thursday.

            Two things for next week: the supplier switch on Wednesday, and the pop up at the market on Saturday. I'll send the rota tonight.
            """),
        ]
        var created: [Script] = []
        for (index, sample) in samples.enumerated() {
            let script = Script(title: sample.0, content: sample.1)
            script.updatedAt = Date.now.addingTimeInterval(Double(-index) * 3_600)
            context.insert(script)
            created.append(script)
        }
        try? context.save()
        return created
    }

    // MARK: - Capture

    private func capture<Content: View>(
        _ name: String,
        wait seconds: Double,
        services: AppServices,
        @ViewBuilder content: () -> Content
    ) async throws {
        let root = content()
            .environment(services.preferences)
            .environment(services.recordings)
            .environment(services.photos)
            .environment(services.permissions)
            .environment(services.entitlements)
            .environment(services.purchases)
            .environment(services.looks)
            .modelContainer(services.modelContainer)

        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let newWindow = UIWindow(windowScene: scene)
        newWindow.frame = scene.screen.bounds
        newWindow.windowLevel = .alert + 1
        newWindow.rootViewController = UIHostingController(rootView: root)
        newWindow.makeKeyAndVisible()
        window = newWindow

        try await Task.sleep(for: .seconds(seconds))

        let ready = folder.appendingPathComponent(name + ".ready")
        let image = folder.appendingPathComponent(name + ".png")
        try? FileManager.default.removeItem(at: image)
        try Data().write(to: ready)
        let deadline = Date.now.addingTimeInterval(90)
        while !FileManager.default.fileExists(atPath: image.path) {
            if Date.now > deadline {
                XCTFail("No screenshot was taken for \(name)")
                return
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        try? FileManager.default.removeItem(at: ready)
    }
}

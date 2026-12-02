import SwiftUI
import UserNotifications
import PocketKit
import NutriPlan

/// NutriPlan outside the Pocket hub: creates the module context the hub would provide (own
/// defaults suite and storage folder), routes notification taps, `nutriplan://` links and
/// opened backup files the way the hub does, and shows the same root view.
@main
struct NutriPlanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            NutriPlanRootView(context: StandaloneHost.context, showsHubButton: false)
                .onOpenURL { url in StandaloneHost.open(url) }
        }
    }
}

@MainActor
enum StandaloneHost {
    static let moduleID = "nutriplan"

    static let context: ModuleContext = {
        let defaults = UserDefaults(suiteName: ModuleContext.defaultsSuiteName(for: moduleID)) ?? .standard
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let context = ModuleContext(moduleID: moduleID, defaults: defaults,
                                    storageDirectory: support.appendingPathComponent("Modules/\(moduleID)", isDirectory: true),
                                    moduleName: "NutriPlan")
        #if DEBUG
        DebugLaunch.prepare(defaults: defaults, storage: context.storageDirectory)
        #endif
        NutriPlanModule.didLaunch(context: context)
        #if DEBUG
        if let route = UserDefaults.standard.string(forKey: "nutriplanRoute") {
            context.deliverRoute(route)
        }
        // `-nutriplanOpenFile Documents/x.nutriplan`: open a file from the app's home, as AirDrop would.
        if let path = UserDefaults.standard.string(forKey: "nutriplanOpenFile") {
            context.deliverOpenFile(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path))
        }
        DebugLaunch.afterLaunch(context: context)
        #endif
        return context
    }()

    /// `nutriplan://nutriplan/<route>` links, or a backup/CSV file opened in the app.
    static func open(_ url: URL) {
        if url.isFileURL {
            context.deliverOpenFile(url)
            return
        }
        guard url.scheme == "nutriplan" else { return }
        context.deliverRoute(url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
}

/// Shows banners in the foreground and routes notification taps, as the hub does.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        MainActor.assumeIsolated { _ = StandaloneHost.context }
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        var payload = ModuleNotifier.stringPayload(response.notification.request.content.userInfo)
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let link = payload[ModuleNotifier.linkKey].flatMap(ModuleLink.init(string:))
        payload[ModuleNotifier.moduleKey] = nil
        payload[ModuleNotifier.linkKey] = nil
        await MainActor.run { [payload] in
            StandaloneHost.context.deliverNotificationTap(payload)
            if let link { StandaloneHost.context.deliverRoute(link.route) }
        }
    }
}

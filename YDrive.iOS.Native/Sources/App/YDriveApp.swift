import SwiftUI
import UIKit

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - App & Scene Delegates for Home Screen Quick Actions
// ─────────────────────────────────────────────────────────────────────────────

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let shortcutItem = options.shortcutItem {
            _ = QuickActionManager.shared.handleShortcutItem(shortcutItem)
        }
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let handled = QuickActionManager.shared.handleShortcutItem(shortcutItem)
        completionHandler(handled)
    }
}

@MainActor
enum AppThemeManager {
    static func colorScheme(for appTheme: String) -> ColorScheme? {
        switch appTheme {
        case "dark":  return .dark
        case "light": return .light
        default:      return nil
        }
    }

    static func interfaceStyle(for appTheme: String) -> UIUserInterfaceStyle {
        switch appTheme {
        case "dark":  return .dark
        case "light": return .light
        default:      return .unspecified
        }
    }

    /// Synchronizes `overrideUserInterfaceStyle` across all connected UIWindows and
    /// their presented view controllers (including open `.sheet` presentations) so
    /// switching back to System (`.unspecified`) updates instantaneously.
    static func applyInterfaceStyle(for appTheme: String) {
        let style = interfaceStyle(for: appTheme)
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
                var presented = window.rootViewController?.presentedViewController
                while let vc = presented {
                    vc.overrideUserInterfaceStyle = style
                    presented = vc.presentedViewController
                }
            }
        }
    }
}

@main
struct YDriveApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("appTheme") private var appTheme = "system"

    init() {
        UserDefaults.standard.register(defaults: [
            "buttonColorsEnabled": false,
            "hapticFeedback": true,
            "libraryViewMode": "grid"
        ])
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(AppThemeManager.colorScheme(for: appTheme))
                .onAppear {
                    AppThemeManager.applyInterfaceStyle(for: appTheme)
                }
                .onChange(of: appTheme) { _, newTheme in
                    AppThemeManager.applyInterfaceStyle(for: newTheme)
                }
        }
    }
}

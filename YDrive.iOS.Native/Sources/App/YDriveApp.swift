import SwiftUI
import UIKit
import ObjectiveC.runtime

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
                if let rootVC = window.rootViewController {
                    applyInterfaceStyle(style, to: rootVC)
                }
            }
        }
    }

    private static func applyInterfaceStyle(_ style: UIUserInterfaceStyle, to viewController: UIViewController) {
        viewController.overrideUserInterfaceStyle = style
        for child in viewController.children {
            applyInterfaceStyle(style, to: child)
        }
        if let presented = viewController.presentedViewController {
            applyInterfaceStyle(style, to: presented)
        }
    }
}

@MainActor
final class SystemHomeBarManager {
    static let shared = SystemHomeBarManager()

    nonisolated(unsafe) static var isEmulatorActiveFlag: Bool = false

    private(set) var isEmulatorActive: Bool = false
    private var swizzledVCClasses = Set<ObjectIdentifier>()

    private init() {}

    func setEmulatorActive(_ active: Bool) {
        isEmulatorActive = active
        Self.isEmulatorActiveFlag = active
        applyToAllWindows()

        DispatchQueue.main.async { [weak self] in
            self?.applyToAllWindows()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.applyToAllWindows()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.applyToAllWindows()
        }
    }

    func applyToAllWindows() {
        ensureClassConfigured(UIViewController.self)
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if let rootVC = window.rootViewController {
                    configureHierarchy(rootVC)
                }
            }
        }
    }

    func configureHierarchy(_ vc: UIViewController) {
        ensureViewControllerConfigured(vc)
        vc.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        vc.setNeedsUpdateOfHomeIndicatorAutoHidden()
        for child in vc.children {
            configureHierarchy(child)
        }
        if let presented = vc.presentedViewController {
            configureHierarchy(presented)
        }
    }

    func ensureViewControllerConfigured(_ vc: UIViewController) {
        var classes: [AnyClass] = []
        var curr: AnyClass? = type(of: vc)
        while let c = curr, c != UIResponder.self && c != NSObject.self {
            classes.append(c)
            curr = class_getSuperclass(c)
        }
        for cls in classes.reversed() {
            ensureClassConfigured(cls)
        }
    }

    private func ensureClassConfigured(_ cls: AnyClass) {
        let id = ObjectIdentifier(cls)
        guard !swizzledVCClasses.contains(id) else { return }
        swizzledVCClasses.insert(id)

        let superCls: AnyClass? = (cls == UIViewController.self) ? nil : class_getSuperclass(cls)

        // 1. preferredScreenEdgesDeferringSystemGestures: [.bottom] in game, [] in library
        let edgeSel = #selector(getter: UIViewController.preferredScreenEdgesDeferringSystemGestures)
        if let method = class_getInstanceMethod(cls, edgeSel) {
            let superMethod = superCls.flatMap { class_getInstanceMethod($0, edgeSel) }
            if cls == UIViewController.self || method != superMethod {
                let block: @convention(block) (AnyObject) -> UInt = { _ in
                    SystemHomeBarManager.isEmulatorActiveFlag ? UIRectEdge.bottom.rawValue : UIRectEdge().rawValue
                }
                let newImp = imp_implementationWithBlock(block)
                if !class_addMethod(cls, edgeSel, newImp, method_getTypeEncoding(method)) {
                    method_setImplementation(method, newImp)
                }
            }
        }

        // 2. childForScreenEdgesDeferringSystemGestures -> nil
        let childEdgeSel = #selector(getter: UIViewController.childForScreenEdgesDeferringSystemGestures)
        if let method = class_getInstanceMethod(cls, childEdgeSel) {
            let superMethod = superCls.flatMap { class_getInstanceMethod($0, childEdgeSel) }
            if cls == UIViewController.self || method != superMethod {
                let block: @convention(block) (AnyObject) -> UIViewController? = { _ in nil }
                let newImp = imp_implementationWithBlock(block)
                if !class_addMethod(cls, childEdgeSel, newImp, method_getTypeEncoding(method)) {
                    method_setImplementation(method, newImp)
                }
            }
        }

        // 3. prefersHomeIndicatorAutoHidden: true in game, false in library
        let autoHideSel = #selector(getter: UIViewController.prefersHomeIndicatorAutoHidden)
        if let method = class_getInstanceMethod(cls, autoHideSel) {
            let superMethod = superCls.flatMap { class_getInstanceMethod($0, autoHideSel) }
            if cls == UIViewController.self || method != superMethod {
                let block: @convention(block) (AnyObject) -> Bool = { _ in
                    SystemHomeBarManager.isEmulatorActiveFlag
                }
                let newImp = imp_implementationWithBlock(block)
                if !class_addMethod(cls, autoHideSel, newImp, method_getTypeEncoding(method)) {
                    method_setImplementation(method, newImp)
                }
            }
        }

        // 4. childForHomeIndicatorAutoHidden -> nil
        let childAutoHideSel = #selector(getter: UIViewController.childForHomeIndicatorAutoHidden)
        if let method = class_getInstanceMethod(cls, childAutoHideSel) {
            let superMethod = superCls.flatMap { class_getInstanceMethod($0, childAutoHideSel) }
            if cls == UIViewController.self || method != superMethod {
                let block: @convention(block) (AnyObject) -> UIViewController? = { _ in nil }
                let newImp = imp_implementationWithBlock(block)
                if !class_addMethod(cls, childAutoHideSel, newImp, method_getTypeEncoding(method)) {
                    method_setImplementation(method, newImp)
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
                    SystemHomeBarManager.shared.applyToAllWindows()
                }
                .onChange(of: appTheme) { _, newTheme in
                    AppThemeManager.applyInterfaceStyle(for: newTheme)
                }
        }
    }
}

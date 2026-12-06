import UIKit

/// 屏幕方向与 iPhone Duo 折叠态适配：
/// - 普通紧凑宽度 iPhone 保持竖屏，避免轻抛耳机时界面意外旋转；
/// - iPhone Duo（iPhone19,4）不锁定方向，确保展开内屏（天然横屏）与外屏切换时永不抢态或黑边；
/// - iPad 及任意 regular 宽度窗口自由支持全方向。
@MainActor
enum OrientationLock {
    static let isDuo: Bool = {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["JIAOBEI_DEV_DUO"] != nil { return true }
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        #else
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        #endif
        return model == "iPhone19,4"
    }()

    static func isFree(_ scene: UIWindowScene?) -> Bool {
        if UIDevice.current.userInterfaceIdiom == .pad { return true }
        if isDuo { return true }
        guard let scene else { return false }
        return scene.traitCollection.horizontalSizeClass == .regular
    }

    static func supported(for window: UIWindow?) -> UIInterfaceOrientationMask {
        isFree(window?.windowScene) ? .all : .portrait
    }

    static func sizeClassChanged() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var vc = window.rootViewController
                while let current = vc {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = current.presentedViewController
                }
            }
            if !isFree(scene) {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }
}

final class JiaobeiAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationLock.supported(for: window)
    }
}

import SwiftUI
import UIKit

/// Quản lý cửa sổ mặt nạ Máy tính độc lập (UIWindow riêng),
/// giúp che kín toàn bộ ứng dụng (kể cả Sheet / FullScreenCover) mà không làm lệch Safe Area hay layout của app chính.
@MainActor
final class LockWindowManager {
    static let shared = LockWindowManager()
    private var lockWindow: UIWindow?

    private init() {}

    func showLockScreen(onUnlock: @escaping () -> Void) {
        if let existing = lockWindow {
            existing.isHidden = false
            existing.makeKeyAndVisible()
            return
        }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let windowScene = scenes.first(where: {
            $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
        }) ?? scenes.first else {
            return
        }

        let window = UIWindow(windowScene: windowScene)
        window.windowLevel = .alert + 10
        let hosting = UIHostingController(rootView: CalculatorMaskView(onUnlock: onUnlock))
        hosting.view.backgroundColor = .black
        window.rootViewController = hosting
        window.makeKeyAndVisible()
        self.lockWindow = window
    }

    func hideLockScreen() {
        guard let window = lockWindow else { return }
        window.isHidden = true
        self.lockWindow = nil

        let mainWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.windowLevel == .normal }
        mainWindow?.makeKey()
    }
}

@main
struct DataGalleryApp: App {
    @StateObject private var dataManager = DataManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("autoLockTimeoutSeconds") private var autoLockTimeoutSeconds: Int = 0
    @State private var hasUnlockedOnce: Bool = false
    @State private var isUnlocked: Bool = false
    @State private var lastBackgroundDate: Date? = nil

    var body: some Scene {
        WindowGroup {
            Group {
                if hasUnlockedOnce {
                    ContentView()
                        .environmentObject(dataManager)
                } else {
                    CalculatorMaskView {
                        hasUnlockedOnce = true
                        isUnlocked = true
                    }
                }
            }
            .onChange(of: scenePhase) { newPhase in
                guard hasUnlockedOnce else { return }

                switch newPhase {
                case .inactive:
                    // Che tạm mặt nạ Máy tính trên UIWindow riêng khi thu nhỏ vào đa nhiệm
                    LockWindowManager.shared.showLockScreen {
                        isUnlocked = true
                        LockWindowManager.shared.hideLockScreen()
                    }
                case .background:
                    lastBackgroundDate = Date()
                    if autoLockTimeoutSeconds <= 0 {
                        // Khóa ngay lập tức khi chuyển ứng dụng
                        isUnlocked = false
                    }
                    LockWindowManager.shared.showLockScreen {
                        isUnlocked = true
                        LockWindowManager.shared.hideLockScreen()
                    }
                case .active:
                    if isUnlocked, autoLockTimeoutSeconds > 0, let bgDate = lastBackgroundDate {
                        if Date().timeIntervalSince(bgDate) >= Double(autoLockTimeoutSeconds) {
                            isUnlocked = false
                        }
                    }
                    lastBackgroundDate = nil

                    if isUnlocked {
                        LockWindowManager.shared.hideLockScreen()
                    } else {
                        LockWindowManager.shared.showLockScreen {
                            isUnlocked = true
                            LockWindowManager.shared.hideLockScreen()
                        }
                    }
                @unknown default:
                    break
                }
            }
        }
    }
}

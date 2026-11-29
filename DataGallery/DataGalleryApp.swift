import SwiftUI

@main
struct DataGalleryApp: App {
    @StateObject private var dataManager = DataManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var hasUnlockedOnce: Bool = false
    @State private var isUnlocked: Bool = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                if hasUnlockedOnce {
                    ContentView()
                        .environmentObject(dataManager)
                        .allowsHitTesting(isUnlocked && scenePhase == .active)
                        .accessibilityHidden(!isUnlocked || scenePhase != .active)
                }

                // Khi chưa mở khóa HOẶC khi thu nhỏ/sụp app xuống (.inactive / .background),
                // phủ mặt nạ Máy tính lên trên cùng nhưng vẫn giữ nguyên trạng thái app chính bên dưới.
                if !isUnlocked || scenePhase != .active {
                    CalculatorMaskView {
                        hasUnlockedOnce = true
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isUnlocked = true
                        }
                    }
                    .zIndex(10)
                    .transition(.opacity)
                }
            }
            .onChange(of: scenePhase) { newPhase in
                if newPhase == .background {
                    // Khi sụp app xuống nền / khóa máy -> chỉ khóa bằng mặt nạ Máy tính, giữ nguyên trạng thái app chính
                    isUnlocked = false
                }
            }
        }
    }
}

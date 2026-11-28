import SwiftUI

@main
struct DataGalleryApp: App {
    @StateObject private var dataManager = DataManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var isUnlocked: Bool = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                if isUnlocked {
                    ContentView()
                        .environmentObject(dataManager)
                }

                // Khi chưa mở khóa HOẶC khi thu nhỏ app xuống (.inactive / .background),
                // luôn phủ mặt nạ Máy tính lên trên cùng để giấu toàn bộ hình ảnh/video sau cùng.
                if !isUnlocked || scenePhase != .active {
                    CalculatorMaskView {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isUnlocked = true
                        }
                    }
                    .transition(.opacity)
                }
            }
            .onChange(of: scenePhase) { newPhase in
                if newPhase == .background {
                    // Khi sụp app xuống nền / khóa máy -> thoát chức năng chính và quay về mặt nạ Máy tính
                    isUnlocked = false
                }
            }
        }
    }
}

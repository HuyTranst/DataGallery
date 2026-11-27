import SwiftUI

@main
struct DataGalleryApp: App {
    @StateObject private var dataManager = DataManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var isUnlocked: Bool = false

    var body: some Scene {
        WindowGroup {
            Group {
                if isUnlocked {
                    ContentView()
                        .environmentObject(dataManager)
                } else {
                    CalculatorMaskView {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isUnlocked = true
                        }
                    }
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

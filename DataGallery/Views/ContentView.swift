import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var dataManager: DataManager
    @State private var selectedTab: Int = 0 // Mặc định mở tab Album (0)

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                NavigationView {
                    AlbumsView()
                }
                .navigationViewStyle(.stack)
                .tabItem {
                    Label("Album", systemImage: "rectangle.stack")
                }
                .tag(0)

                VideoEditorHubView(isEmbeddedTab: true)
                    .environmentObject(dataManager)
                    .tabItem {
                        Label("Biên tập", systemImage: "film.stack")
                    }
                    .tag(1)

                NavigationView {
                    GalleryGridView(album: nil)
                }
                .navigationViewStyle(.stack)
                .tabItem {
                    Label("Thư viện", systemImage: "photo.on.rectangle.angled")
                }
                .tag(2)
            }

            if dataManager.isImporting {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()

                VStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(1.2)
                    Text(dataManager.importProgressText.isEmpty ? "Đang sao chép vào data..." : dataManager.importProgressText)
                        .font(.subheadline.weight(.medium))
                }
                .padding(24)
                .background(.ultraThickMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .alert("Thông báo", isPresented: Binding(
            get: { dataManager.lastErrorMessage != nil },
            set: { if !$0 { dataManager.lastErrorMessage = nil } }
        )) {
            Button("Đóng", role: .cancel) {
                dataManager.lastErrorMessage = nil
            }
        } message: {
            Text(dataManager.lastErrorMessage ?? "")
        }
    }
}

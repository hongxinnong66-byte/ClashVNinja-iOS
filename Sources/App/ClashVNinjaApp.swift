import SwiftUI

@main
struct ClashVNinjaApp: App {
    @StateObject private var viewModel = RelayViewModel()

    var body: some Scene {
        WindowGroup {
            MainTabContainerView()
                .environmentObject(viewModel)
        }
    }
}

struct MainTabContainerView: View {
    @EnvironmentObject private var vm: RelayViewModel

    var body: some View {
        TabView {
            NavigationStack {
                HomeDashboardView()
            }
            .tabItem {
                Label("首页", systemImage: "house.fill")
            }

            NavigationStack {
                ProxiesAndSubsView()
            }
            .tabItem {
                Label("节点与订阅", systemImage: "point.3.connected.trianglepath.dotted")
            }

            NavigationStack {
                ActiveConnectionsView()
            }
            .tabItem {
                Label("连接", systemImage: "globe.asia.australia.fill")
            }

            NavigationStack {
                SpeedOptimizationView()
            }
            .tabItem {
                Label("中转加速", systemImage: "bolt.shield.fill")
            }
        }
        .tint(Color(red: 0.09, green: 0.47, blue: 0.95))
        .alert("提示", isPresented: Binding(
            get: { vm.alertMessage != nil },
            set: { if !$0 { vm.alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) { vm.alertMessage = nil }
        } message: {
            Text(vm.alertMessage ?? "")
        }
    }
}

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

    @AppStorage("cvn.theme") var theme = 0
    var body: some View {
        TabView {
            NavigationStack {
                HomeDashboardView()
            }
            .tabItem {
                Label("首页", systemImage: "house.fill")
            }

            NavigationStack {
                ProxyGroupsView()
            }
            .tabItem {
                Label("代理", systemImage: "point.3.connected.trianglepath.dotted")
            }

            NavigationStack { RulesView() }
                .tabItem { Label("规则", systemImage: "arrow.triangle.branch") }

            NavigationStack {
                ActiveConnectionsView()
            }
            .tabItem {
                Label("连接", systemImage: "globe.asia.australia.fill")
            }

            NavigationStack {
                ToolsView()
            }
            .tabItem {
                Label("更多", systemImage: "ellipsis.circle.fill")
            }
        }
        .preferredColorScheme(theme == 0 ? nil : (theme == 1 ? .light : .dark))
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

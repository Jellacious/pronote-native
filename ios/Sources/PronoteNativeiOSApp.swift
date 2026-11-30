import SwiftUI

@main
struct PronoteNativeiOSApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var viewModel: AppViewModel

    init() {
        let appSettings = AppSettings()
        _settings = StateObject(wrappedValue: appSettings)
        _viewModel = StateObject(wrappedValue: AppViewModel(settings: appSettings))
    }

    var body: some Scene {
        WindowGroup {
            RootContentView(viewModel: viewModel, settings: settings)
        }
    }
}

private struct RootContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Group {
            if viewModel.credentials != nil {
                MainTabView(viewModel: viewModel)
                    .task {
                        await viewModel.autoLoginIfNeeded()
                    }
            } else {
                LoginView(viewModel: viewModel)
            }
        }
        .environmentObject(settings)
        .preferredColorScheme(settings.colorScheme)
        .onAppear {
            let vm = viewModel
            NotificationManager.shared.configure { [weak vm] section in
                vm?.selectedSection = section
            }
        }
    }
}

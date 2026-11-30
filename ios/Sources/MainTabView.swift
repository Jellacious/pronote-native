import SwiftUI

private enum MainTab: Hashable {
    case home
    case timetable
    case assignments
    case grades
    case more
}

private enum MoreDestination: Hashable {
    case notebook
    case messages
    case menus
    case settings
}

struct MainTabView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var selectedTab: MainTab = .home
    @State private var morePath: [MoreDestination] = []

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(viewModel: viewModel)
                .tabItem {
                    Label("Accueil", systemImage: "house")
                }
                .tag(MainTab.home)

            TimetableView(viewModel: viewModel)
                .tabItem {
                    Label("EDT", systemImage: "calendar")
                }
                .tag(MainTab.timetable)

            AssignmentsView(viewModel: viewModel)
                .tabItem {
                    Label("Devoirs", systemImage: "book.closed")
                }
                .badge(viewModel.undoneAssignmentsCount)
                .tag(MainTab.assignments)

            GradesView(viewModel: viewModel)
                .tabItem {
                    Label("Notes", systemImage: "chart.bar.xaxis")
                }
                .tag(MainTab.grades)

            moreTab
                .tabItem {
                    Label("Plus", systemImage: "ellipsis.circle")
                }
                .badge(viewModel.unreadMessagesCount)
                .tag(MainTab.more)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if viewModel.isOffline {
                offlineBanner
            }
        }
        .onAppear {
            syncTabFromSection(viewModel.selectedSection)
        }
        .onChange(of: selectedTab) { _, newTab in
            switch newTab {
            case .home:
                if viewModel.selectedSection != .home {
                    viewModel.selectedSection = .home
                }
            case .timetable:
                if viewModel.selectedSection != .timetable {
                    viewModel.selectedSection = .timetable
                }
            case .assignments:
                if viewModel.selectedSection != .assignments {
                    viewModel.selectedSection = .assignments
                }
            case .grades:
                if viewModel.selectedSection != .grades {
                    viewModel.selectedSection = .grades
                }
            case .more:
                break
            }
        }
        .onChange(of: viewModel.selectedSection) { _, newSection in
            syncTabFromSection(newSection)
            Task {
                await viewModel.loadSection(newSection)
            }
        }
    }

    private var moreTab: some View {
        NavigationStack(path: $morePath) {
            List {
                if let creds = viewModel.credentials {
                    Section {
                        HStack(spacing: 12) {
                            Text(initials(from: creds.studentName))
                                .font(.headline.bold())
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(
                                    LinearGradient(
                                        colors: [Color.accentColor, Color.indigo],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: Circle()
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(creds.studentName)
                                    .font(.headline)
                                    .lineLimit(1)
                                if !creds.schoolName.isEmpty {
                                    Text(creds.schoolName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                syncStatusLine
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("Scolarité") {
                    NavigationLink(value: MoreDestination.notebook) {
                        HStack(spacing: 12) {
                            SectionIconBadge(systemImage: "person.text.rectangle", color: .purple)
                            Text("Vie scolaire")
                                .font(.body.weight(.medium))
                        }
                    }

                    NavigationLink(value: MoreDestination.messages) {
                        HStack(spacing: 12) {
                            SectionIconBadge(systemImage: "tray.full", color: .pink)
                            Text("Messages & Infos")
                                .font(.body.weight(.medium))
                            Spacer()
                            if viewModel.unreadMessagesCount > 0 {
                                Text("\(viewModel.unreadMessagesCount)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.2), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }

                    NavigationLink(value: MoreDestination.menus) {
                        HStack(spacing: 12) {
                            SectionIconBadge(systemImage: "fork.knife", color: .green)
                            Text("Cantine")
                                .font(.body.weight(.medium))
                        }
                    }
                }

                Section("Application") {
                    NavigationLink(value: MoreDestination.settings) {
                        HStack(spacing: 12) {
                            SectionIconBadge(systemImage: "gearshape", color: .gray)
                            Text("Réglages")
                                .font(.body.weight(.medium))
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Plus")
            .navigationDestination(for: MoreDestination.self) { destination in
                switch destination {
                case .notebook:
                    NotebookView(viewModel: viewModel)
                        .task { await viewModel.loadSection(.notebook) }
                case .messages:
                    MessagesView(viewModel: viewModel)
                        .task { await viewModel.loadSection(.messages) }
                case .menus:
                    MenusView(viewModel: viewModel)
                        .task { await viewModel.loadSection(.menus) }
                case .settings:
                    SettingsView(viewModel: viewModel)
                }
            }
        }
    }

    private func syncTabFromSection(_ section: AppSection) {
        switch section {
        case .home:
            selectedTab = .home
        case .timetable:
            selectedTab = .timetable
        case .assignments:
            selectedTab = .assignments
        case .grades:
            selectedTab = .grades
        case .notebook:
            selectedTab = .more
            if morePath.last != .notebook {
                morePath = [.notebook]
            }
        case .messages:
            selectedTab = .more
            if morePath.last != .messages {
                morePath = [.messages]
            }
        case .menus:
            selectedTab = .more
            if morePath.last != .menus {
                morePath = [.menus]
            }
        }
    }

    @ViewBuilder
    private var syncStatusLine: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            if viewModel.isLoading {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Actualisation…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            } else if let notice = viewModel.statusNotice {
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(notice)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            } else if let until = viewModel.rateLimitUntil, now < until {
                let mins = max(1, Int(ceil(until.timeIntervalSince(now) / 60)))
                HStack(spacing: 6) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                    Text("Pause Pronote (\(mins) min)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                }
            } else if viewModel.isOffline {
                HStack(spacing: 6) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                    Text("Hors-ligne (cache)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                }
            } else if let updated = viewModel.lastUpdatedDate(for: viewModel.selectedSection) {
                let elapsed = max(0, Int(now.timeIntervalSince(updated) / 60))
                HStack(spacing: 6) {
                    Circle().fill(Color.green.opacity(0.8)).frame(width: 6, height: 6)
                    Text(elapsed < 1 ? "Synchronisé · à l'instant" : "Synchronisé · il y a \(elapsed) min")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var offlineBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash")
                .foregroundStyle(.orange)
            Text(offlineBannerText)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
            Button("Réessayer") {
                Task {
                    await viewModel.loadSection(viewModel.selectedSection, forceRefresh: true)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.isLoading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .background(Color.orange.opacity(0.14))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var offlineBannerText: String {
        if let updated = viewModel.lastUpdatedDate(for: viewModel.selectedSection) {
            let df = DateFormatter()
            df.locale = Locale(identifier: "fr_FR")
            df.dateFormat = "d MMM à HH:mm"
            return "Hors-ligne — cache du \(df.string(from: updated))"
        }
        return "Mode hors-ligne — aucune donnée en cache"
    }

    private func initials(from name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        let chars = parts.compactMap { $0.first }
        return chars.isEmpty ? "P" : String(chars).uppercased()
    }
}

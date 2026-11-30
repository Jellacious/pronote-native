import SwiftUI

struct MessagesView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var tab: Int = 0 // 0 = Discussions, 1 = Informations
    @State private var searchText: String = ""
    @State private var showOnlyUnread: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            if let error = viewModel.errorMessage {
                SectionErrorBanner(message: error, viewModel: viewModel) {
                    await viewModel.loadMessages(forceRefresh: true)
                }
            }

            VStack(spacing: 8) {
                Picker("Onglet", selection: $tab) {
                    Text("Discussions").tag(0)
                    Text("Informations").tag(1)
                }
                .pickerStyle(.segmented)

                HStack {
                    Button {
                        showOnlyUnread.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showOnlyUnread ? "checkmark.circle.fill" : "circle")
                            Text("Non lus uniquement")
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            showOnlyUnread ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(showOnlyUnread ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if viewModel.isLoading && viewModel.messages == nil {
                Spacer()
                ProgressView("Chargement des messages…")
                Spacer()
            } else if let snapshot = viewModel.messages {
                listContent(snapshot)
            } else {
                ScrollView {
                    Text("Aucun message.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                }
                .refreshable {
                    await viewModel.loadMessages(forceRefresh: true)
                }
            }
        }
        .background(AmbientBackground())
        .navigationTitle("Messages & Infos")
        .searchable(text: $searchText, prompt: "Rechercher…")
    }

    @ViewBuilder
    private func listContent(_ snapshot: MessagesSnapshot) -> some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if tab == 0 {
            let items = snapshot.discussions.filter { disc in
                let matchesUnread = !showOnlyUnread || disc.unreadCount > 0
                let matchesQuery = query.isEmpty ||
                    disc.subject.lowercased().contains(query) ||
                    disc.creator.lowercased().contains(query)
                return matchesUnread && matchesQuery
            }

            if items.isEmpty {
                ScrollView {
                    Text("Aucune discussion")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                }
                .refreshable {
                    await viewModel.loadMessages(forceRefresh: true)
                }
            } else {
                List(items) { disc in
                    NavigationLink {
                        DiscussionDetailView(discussion: disc, viewModel: viewModel)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(disc.subject)
                                    .font(.subheadline.weight(disc.unreadCount > 0 ? .bold : .semibold))
                                    .lineLimit(1)
                                Spacer()
                                if disc.unreadCount > 0 {
                                    Circle()
                                        .fill(Color.accentColor)
                                        .frame(width: 8, height: 8)
                                }
                            }
                            HStack {
                                Text(disc.creator)
                                    .lineLimit(1)
                                Spacer()
                                Text(shortDate(disc.date))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable {
                    await viewModel.loadMessages(forceRefresh: true)
                }
            }
        } else {
            let items = snapshot.news.filter { item in
                let matchesUnread = !showOnlyUnread || !item.read
                let matchesQuery = query.isEmpty ||
                    item.title.lowercased().contains(query) ||
                    item.author.lowercased().contains(query)
                return matchesUnread && matchesQuery
            }

            if items.isEmpty {
                ScrollView {
                    Text("Aucune information")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                }
                .refreshable {
                    await viewModel.loadMessages(forceRefresh: true)
                }
            } else {
                List(items) { item in
                    NavigationLink {
                        NewsDetailView(item: item, viewModel: viewModel)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.title)
                                    .font(.subheadline.weight(item.read ? .semibold : .bold))
                                    .lineLimit(2)
                                Spacer()
                                if !item.read {
                                    Circle()
                                        .fill(Color.accentColor)
                                        .frame(width: 8, height: 8)
                                }
                            }
                            HStack {
                                Text(item.author)
                                    .lineLimit(1)
                                Spacer()
                                Text(shortDate(item.date))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable {
                    await viewModel.loadMessages(forceRefresh: true)
                }
            }
        }
    }

    private func shortDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "d MMM"
        return df.string(from: date)
    }
}

private struct DiscussionDetailView: View {
    let discussion: DiscussionSummary
    @ObservedObject var viewModel: AppViewModel
    @State private var replyText: String = ""
    @State private var isSending: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.isLoadingDiscussion {
                Spacer()
                ProgressView("Chargement des messages…")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(discussion.subject)
                                .font(.title3.bold())
                            Text(discussion.creator)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 4)

                        ForEach(viewModel.selectedDiscussionMessages) { msg in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(msg.author)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(msg.isMe ? Color.accentColor : Color.primary)
                                    Spacer()
                                    Text(dateTime(msg.date))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(msg.content)
                                    .font(.body)
                                    .textSelection(.enabled)

                                if !msg.attachments.isEmpty {
                                    FlowAttachmentRow(attachments: msg.attachments)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                msg.isMe ? Color.accentColor.opacity(0.12) : Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(AmbientBackground())
        .navigationTitle("Discussion")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !discussion.closed {
                let canSend = !replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
                HStack(spacing: 8) {
                    TextField("Répondre à la discussion…", text: $replyText, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        sendReply()
                    } label: {
                        if isSending {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "paperplane.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
        .task {
            await viewModel.openDiscussion(discussion)
        }
    }

    private func sendReply() {
        let content = replyText
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isSending = true
        Task {
            let ok = await viewModel.sendReply(discussionID: discussion.id, content: content)
            if ok {
                replyText = ""
            }
            isSending = false
        }
    }

    private func dateTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "d MMM yyyy · HH:mm"
        return df.string(from: date)
    }
}

private struct NewsDetailView: View {
    let item: NewsEntry
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.title)
                    .font(.title3.bold())

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.author)
                    HStack(spacing: 6) {
                        Text(dateTime(item.date))
                        if let cat = item.category {
                            Text("· \(cat)")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Divider()

                Text(item.content.isEmpty ? "Contenu vide." : item.content)
                    .font(.body)
                    .textSelection(.enabled)

                if !item.attachments.isEmpty {
                    Divider()
                    FlowAttachmentRow(attachments: item.attachments)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(AmbientBackground())
        .navigationTitle("Information")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !item.read {
                await viewModel.markNewsAsRead(item)
            }
        }
    }

    private func dateTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "d MMM yyyy · HH:mm"
        return df.string(from: date)
    }
}

struct SectionErrorBanner: View {
    let message: String
    @ObservedObject var viewModel: AppViewModel
    let onRetry: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .lineLimit(3)
                    .textSelection(.enabled)
                Spacer()
                Button {
                    viewModel.errorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Réessayer") {
                    Task { await onRetry() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Reconnecter") {
                    viewModel.logout()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

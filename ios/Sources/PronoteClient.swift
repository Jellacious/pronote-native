import Foundation
import WebKit

enum PronoteClientError: LocalizedError {
    case nodeNotFound
    case bridgeNotFound
    case processFailed(String)
    case authenticationFailed(String)
    case invalidResponse
    case requestTimedOut

    var errorDescription: String? {
        switch self {
        case .nodeNotFound:
            return "Moteur JavaScript indisponible sur cet appareil."
        case .bridgeNotFound:
            return "Le module Pawnote (pawnote-bundle.js) est introuvable dans le bundle."
        case .processFailed(let msg):
            return "Erreur bridge Pawnote : \(msg)"
        case .authenticationFailed(let msg):
            return msg
        case .invalidResponse:
            return "Réponse invalide du bridge Pawnote."
        case .requestTimedOut:
            return "Délai d'attente dépassé : le serveur Pronote ne répond pas."
        }
    }
}

private final class ManualRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: (any WKScriptMessageHandlerWithReply)?

    init(_ target: any WKScriptMessageHandlerWithReply) {
        self.target = target
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        guard let target else {
            replyHandler(nil, "Bridge WebView libéré.")
            return
        }
        target.userContentController(userContentController, didReceive: message, replyHandler: replyHandler)
    }
}

@MainActor
private final class WKWebViewBridge: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    private var webView: WKWebView?
    private var isLoaded = false
    private var loadContinuations: [CheckedContinuation<Void, Error>] = []

    private let followSession: URLSession
    private let manualRedirectSession: URLSession
    private let manualRedirectDelegate = ManualRedirectDelegate()

    override init() {
        let followConfig = URLSessionConfiguration.ephemeral
        followConfig.httpShouldSetCookies = false
        followConfig.httpCookieAcceptPolicy = .never
        followConfig.timeoutIntervalForRequest = 25
        followConfig.timeoutIntervalForResource = 30
        followConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.followSession = URLSession(configuration: followConfig)

        let manualConfig = URLSessionConfiguration.ephemeral
        manualConfig.httpShouldSetCookies = false
        manualConfig.httpCookieAcceptPolicy = .never
        manualConfig.timeoutIntervalForRequest = 25
        manualConfig.timeoutIntervalForResource = 30
        manualConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.manualRedirectSession = URLSession(
            configuration: manualConfig,
            delegate: manualRedirectDelegate,
            delegateQueue: nil
        )
        super.init()
    }

    func ensureLoaded() async throws {
        if isLoaded, webView != nil {
            return
        }

        if webView != nil {
            try await withCheckedThrowingContinuation { continuation in
                loadContinuations.append(continuation)
            }
            return
        }

        let bundleURL = try resolveBundleScript()
        let jsSource = try String(contentsOf: bundleURL, encoding: .utf8)

        let userContentController = WKUserContentController()
        let userScript = WKUserScript(
            source: jsSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        userContentController.addUserScript(userScript)
        userContentController.addScriptMessageHandler(
            WeakScriptMessageHandler(self),
            contentWorld: .page,
            name: "swiftFetch"
        )

        let config = WKWebViewConfiguration()
        config.userContentController = userContentController
        config.websiteDataStore = .nonPersistent()

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        self.webView = wv
        self.isLoaded = false

        try await withCheckedThrowingContinuation { continuation in
            loadContinuations.append(continuation)
            let html = "<!doctype html><html><head><meta charset=\"utf-8\"></head><body></body></html>"
            wv.loadHTMLString(html, baseURL: URL(string: "https://localhost"))
        }
    }

    func executeRequest(jsonString: String) async throws -> String {
        try await ensureLoaded()
        guard let webView else {
            throw PronoteClientError.processFailed("WebView Pawnote indisponible.")
        }

        do {
            let result = try await webView.callAsyncJavaScript(
                "return await window.PronoteBridge.handleRequest(payload);",
                arguments: ["payload": jsonString],
                in: nil,
                contentWorld: .page
            )
            guard let responseString = result as? String else {
                throw PronoteClientError.invalidResponse
            }
            return responseString
        } catch let error as PronoteClientError {
            throw error
        } catch {
            throw PronoteClientError.processFailed(error.localizedDescription)
        }
    }

    func reset() {
        if let webView {
            webView.navigationDelegate = nil
            webView.configuration.userContentController.removeAllUserScripts()
            webView.configuration.userContentController.removeScriptMessageHandler(
                forName: "swiftFetch",
                contentWorld: .page
            )
            webView.stopLoading()
        }
        webView = nil
        isLoaded = false
        let pending = loadContinuations
        loadContinuations.removeAll()
        for continuation in pending {
            continuation.resume(throwing: PronoteClientError.processFailed("Bridge réinitialisé."))
        }
    }

    private func resolveBundleScript() throws -> URL {
        if let url = Bundle.main.url(forResource: "pawnote-bundle", withExtension: "js") {
            return url
        }
        if let url = Bundle.main.url(forResource: "pawnote-bundle", withExtension: "js", subdirectory: "Resources") {
            return url
        }
        throw PronoteClientError.bridgeNotFound
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        let pending = loadContinuations
        loadContinuations.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let pending = loadContinuations
        loadContinuations.removeAll()
        reset()
        for continuation in pending {
            continuation.resume(throwing: PronoteClientError.processFailed(error.localizedDescription))
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let pending = loadContinuations
        loadContinuations.removeAll()
        reset()
        for continuation in pending {
            continuation.resume(throwing: PronoteClientError.processFailed(error.localizedDescription))
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reset()
    }

    // MARK: - WKScriptMessageHandlerWithReply

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        guard let body = message.body as? [String: Any],
              let urlString = body["url"] as? String,
              let url = URL(string: urlString) else {
            replyHandler(["error": "URL de requête invalide."], nil)
            return
        }

        let method = (body["method"] as? String) ?? "GET"
        let headers = (body["headers"] as? [String: String]) ?? [:]
        let content = body["content"] as? String
        let redirect = (body["redirect"] as? String) ?? "follow"

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let content {
            request.httpBody = Data(content.utf8)
        }

        let session = (redirect == "manual") ? manualRedirectSession : followSession
        let capturedRequest = request

        Task.detached {
            do {
                let (data, response) = try await session.data(for: capturedRequest)
                guard let httpResponse = response as? HTTPURLResponse else {
                    await MainActor.run {
                        replyHandler(["error": "Réponse HTTP invalide."], nil)
                    }
                    return
                }

                var responseHeaders: [String: String] = [:]
                for (k, v) in httpResponse.allHeaderFields {
                    let keyStr = String(describing: k).lowercased()
                    let valStr = String(describing: v)
                    responseHeaders[keyStr] = valStr
                }

                let text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
                    ?? ""

                let payload: [String: Any] = [
                    "status": httpResponse.statusCode,
                    "headers": responseHeaders,
                    "content": text,
                ]
                await MainActor.run {
                    replyHandler(payload, nil)
                }
            } catch {
                let errMsg = "Network error (\(error.localizedDescription))"
                await MainActor.run {
                    replyHandler(["error": errMsg], nil)
                }
            }
        }
    }
}

actor PronoteClient {
    private struct BridgeLoginRequest: Encodable {
        let action = "login_qr"
        let qr: QRCodePayload
        let pin: String
        let deviceUUID: String
    }

    private struct BridgeTimetableRequest: Encodable {
        let action = "timetable"
        let credentials: SavedCredentials
        let fromISO: String
        let toISO: String
    }

    private struct BridgeCredentialsRequest: Encodable {
        let action: String
        let credentials: SavedCredentials
    }

    private struct BridgeAssignmentStatusRequest: Encodable {
        let action = "assignment_status"
        let credentials: SavedCredentials
        let assignmentID: String
        let done: Bool
    }

    private struct BridgePeriodRequest: Encodable {
        let action: String
        let credentials: SavedCredentials
        let periodID: String?
    }

    private struct BridgeDiscussionMessagesRequest: Encodable {
        let action = "discussion_messages"
        let credentials: SavedCredentials
        let discussionID: String
    }

    private struct BridgeDiscussionSendRequest: Encodable {
        let action = "discussion_send"
        let credentials: SavedCredentials
        let discussionID: String
        let content: String
    }

    private struct BridgeNewsReadRequest: Encodable {
        let action = "news_read"
        let credentials: SavedCredentials
        let newsID: String
    }

    private struct BridgeMenusRequest: Encodable {
        let action = "menus"
        let credentials: SavedCredentials
        let dateISO: String
    }

    private struct BridgeLogoutRequest: Encodable {
        let action = "logout"
    }

    private struct BridgeCourseDTO: Decodable {
        let id: String
        let subject: String
        let teacher: String?
        let room: String?
        let groups: [String]?
        let startISO: String
        let endISO: String
        let colorHex: String?
        let status: String?
        let isCancelled: Bool
        let isModified: Bool
        let isOuting: Bool
        let memo: String?
    }

    private struct BridgeAssignmentDTO: Decodable {
        let id: String
        let subject: String
        let description: String
        let colorHex: String?
        let done: Bool
        let deadlineISO: String
        let difficulty: Int
        let lengthMinutes: Int?
        let attachments: [AttachmentItem]?
    }

    private struct BridgeResourceContentDTO: Decodable {
        let id: String
        let title: String?
        let description: String
        let attachments: [AttachmentItem]?
    }

    private struct BridgeResourceDTO: Decodable {
        let id: String
        let subject: String
        let colorHex: String?
        let startISO: String
        let endISO: String
        let teachers: [String]
        let groups: [String]
        let contents: [BridgeResourceContentDTO]
    }

    private struct BridgeSubjectAverageDTO: Decodable {
        let id: String
        let subject: String
        let colorHex: String?
        let studentDisplay: String
        let studentNumeric: Double?
        let classDisplay: String
        let outOfDisplay: String
        let outOfNumeric: Double
    }

    private struct BridgeGradeDTO: Decodable {
        let id: String
        let subject: String
        let colorHex: String?
        let comment: String?
        let valueDisplay: String
        let valueNumeric: Double?
        let outOfDisplay: String
        let outOfNumeric: Double
        let classAverageDisplay: String
        let minDisplay: String
        let maxDisplay: String
        let coefficient: Double
        let dateISO: String
        let isBonus: Bool
    }

    private struct BridgeGradesOverviewDTO: Decodable {
        let overallAverage: String?
        let classAverage: String?
        let subjectAverages: [BridgeSubjectAverageDTO]
        let grades: [BridgeGradeDTO]
    }

    private struct BridgeAbsenceDTO: Decodable {
        let id: String
        let startISO: String
        let endISO: String
        let justified: Bool
        let hoursMissed: Int
        let minutesMissed: Int
        let reason: String?
    }

    private struct BridgeDelayDTO: Decodable {
        let id: String
        let dateISO: String
        let minutes: Int
        let justified: Bool
        let reason: String?
    }

    private struct BridgeObservationDTO: Decodable {
        let id: String
        let dateISO: String
        let name: String
        let subject: String?
        let reason: String?
    }

    private struct BridgeNotebookDTO: Decodable {
        let absences: [BridgeAbsenceDTO]
        let delays: [BridgeDelayDTO]
        let observations: [BridgeObservationDTO]
    }

    private struct BridgeDiscussionDTO: Decodable {
        let id: String
        let subject: String
        let creator: String
        let dateISO: String
        let unreadCount: Int
        let messageCount: Int
        let closed: Bool
    }

    private struct BridgeDiscussionMessageDTO: Decodable {
        let id: String
        let author: String
        let isMe: Bool
        let dateISO: String
        let content: String
        let attachments: [AttachmentItem]?
    }

    private struct BridgeNewsDTO: Decodable {
        let id: String
        let title: String
        let author: String
        let category: String?
        let dateISO: String
        let read: Bool
        let content: String
        let attachments: [AttachmentItem]?
    }

    private struct BridgeMenuDayDTO: Decodable {
        let id: String
        let dateISO: String
        let lunch: [MealSectionItem]
        let dinner: [MealSectionItem]
    }

    private struct BridgeMenusDTO: Decodable {
        let days: [BridgeMenuDayDTO]
    }

    private struct BridgeResponse: Decodable {
        let ok: Bool
        let error: String?
        let url: String?
        let weekLabels: [String: String]?
        let credentials: SavedCredentials?
        let courses: [BridgeCourseDTO]?
        let assignments: [BridgeAssignmentDTO]?
        let resources: [BridgeResourceDTO]?
        let periods: [PeriodInfo]?
        let selectedPeriodID: String?
        let overview: BridgeGradesOverviewDTO?
        let notebookData: BridgeNotebookDTO?
        let discussions: [BridgeDiscussionDTO]?
        let news: [BridgeNewsDTO]?
        let messages: [BridgeDiscussionMessageDTO]?
        let menusData: BridgeMenusDTO?
    }

    private var bridge: WKWebViewBridge?

    private func getOrCreateBridge() async -> WKWebViewBridge {
        if let bridge {
            return bridge
        }
        let created = await MainActor.run { WKWebViewBridge() }
        self.bridge = created
        return created
    }

    func loginWithQRCode(payload: QRCodePayload, pin: String, deviceUUID: String) async throws -> SavedCredentials {
        let request = BridgeLoginRequest(qr: payload, pin: pin, deviceUUID: deviceUUID)
        let response = try await sendRequest(request)
        guard response.ok, let credentials = response.credentials else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Échec de connexion par QR Code.")
        }
        return credentials
    }

    func fetchTimetableRange(credentials: SavedCredentials, fromDate: Date, toDate: Date) async throws -> (SavedCredentials, [CourseItem], [String: String]) {
        let endOfDay = Calendar(identifier: .iso8601).date(bySettingHour: 23, minute: 59, second: 59, of: toDate) ?? toDate

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let request = BridgeTimetableRequest(
            credentials: credentials,
            fromISO: iso.string(from: fromDate),
            toISO: iso.string(from: endOfDay)
        )
        let response = try await sendRequest(request)
        guard response.ok, let updated = response.credentials else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de charger l'emploi du temps.")
        }

        let courses: [CourseItem] = (response.courses ?? []).compactMap { dto in
            guard let start = parseISO(dto.startISO),
                  let end = parseISO(dto.endISO) else { return nil }
            return CourseItem(
                id: dto.id,
                subject: dto.subject,
                teacher: dto.teacher,
                room: dto.room,
                groups: dto.groups ?? [],
                startDate: start,
                endDate: end,
                colorHex: dto.colorHex,
                status: dto.status,
                isCancelled: dto.isCancelled,
                isModified: dto.isModified,
                isOuting: dto.isOuting,
                memo: dto.memo
            )
        }.sorted { $0.startDate < $1.startDate }

        return (updated, courses, response.weekLabels ?? [:])
    }

    func fetchAssignments(credentials: SavedCredentials) async throws -> (SavedCredentials, [AssignmentItem]) {
        let response = try await sendRequest(BridgeCredentialsRequest(action: "assignments", credentials: credentials))
        guard response.ok, let updated = response.credentials else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de charger les devoirs.")
        }

        let items: [AssignmentItem] = (response.assignments ?? []).compactMap { dto in
            guard let deadline = parseISO(dto.deadlineISO) else { return nil }
            return AssignmentItem(
                id: dto.id,
                subject: dto.subject,
                description: dto.description,
                colorHex: dto.colorHex,
                done: dto.done,
                deadline: deadline,
                difficulty: dto.difficulty,
                lengthMinutes: dto.lengthMinutes,
                attachments: dto.attachments ?? []
            )
        }.sorted { $0.deadline < $1.deadline }

        return (updated, items)
    }

    func fetchResources(credentials: SavedCredentials) async throws -> (SavedCredentials, [LessonResourceItem]) {
        let response = try await sendRequest(BridgeCredentialsRequest(action: "resources", credentials: credentials))
        guard response.ok, let updated = response.credentials else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de charger les contenus de cours.")
        }

        let items: [LessonResourceItem] = (response.resources ?? []).compactMap { dto in
            guard let start = parseISO(dto.startISO),
                  let end = parseISO(dto.endISO) else { return nil }
            let contents = dto.contents.map { c in
                ResourceContentItem(
                    id: c.id,
                    title: c.title,
                    description: c.description,
                    attachments: c.attachments ?? []
                )
            }
            return LessonResourceItem(
                id: dto.id,
                subject: dto.subject,
                colorHex: dto.colorHex,
                startDate: start,
                endDate: end,
                teachers: dto.teachers,
                groups: dto.groups,
                contents: contents
            )
        }.sorted { $0.startDate > $1.startDate }

        return (updated, items)
    }

    func setAssignmentDone(credentials: SavedCredentials, assignmentID: String, done: Bool) async throws {
        let response = try await sendRequest(
            BridgeAssignmentStatusRequest(credentials: credentials, assignmentID: assignmentID, done: done)
        )
        guard response.ok else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de mettre à jour le devoir.")
        }
    }

    func fetchGrades(credentials: SavedCredentials, periodID: String?) async throws -> (SavedCredentials, GradesSnapshot) {
        let response = try await sendRequest(
            BridgePeriodRequest(action: "grades", credentials: credentials, periodID: periodID)
        )
        guard response.ok, let updated = response.credentials, let ov = response.overview else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de charger les notes.")
        }

        let subjectAverages = ov.subjectAverages.map { sa in
            SubjectAverageItem(
                id: sa.id,
                subject: sa.subject,
                colorHex: sa.colorHex,
                studentDisplay: sa.studentDisplay,
                studentNumeric: sa.studentNumeric,
                classDisplay: sa.classDisplay,
                outOfDisplay: sa.outOfDisplay,
                outOfNumeric: sa.outOfNumeric
            )
        }

        let grades: [GradeItem] = ov.grades.compactMap { g in
            guard let date = parseISO(g.dateISO) else { return nil }
            return GradeItem(
                id: g.id,
                subject: g.subject,
                colorHex: g.colorHex,
                comment: g.comment,
                valueDisplay: g.valueDisplay,
                valueNumeric: g.valueNumeric,
                outOfDisplay: g.outOfDisplay,
                outOfNumeric: g.outOfNumeric,
                classAverageDisplay: g.classAverageDisplay,
                minDisplay: g.minDisplay,
                maxDisplay: g.maxDisplay,
                coefficient: g.coefficient,
                date: date,
                isBonus: g.isBonus
            )
        }

        let snapshot = GradesSnapshot(
            periods: response.periods ?? [],
            selectedPeriodID: response.selectedPeriodID,
            overallAverage: ov.overallAverage,
            classAverage: ov.classAverage,
            subjectAverages: subjectAverages,
            grades: grades
        )
        return (updated, snapshot)
    }

    func fetchGradebookPDF(credentials: SavedCredentials, periodID: String?) async throws -> URL {
        let response = try await sendRequest(
            BridgePeriodRequest(action: "gradebook_pdf", credentials: credentials, periodID: periodID)
        )
        guard response.ok, let raw = response.url, let url = URL(string: raw) else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Bulletin PDF indisponible pour cette période.")
        }
        return url
    }

    func fetchNotebook(credentials: SavedCredentials, periodID: String?) async throws -> (SavedCredentials, NotebookSnapshot) {
        let response = try await sendRequest(
            BridgePeriodRequest(action: "notebook", credentials: credentials, periodID: periodID)
        )
        guard response.ok, let updated = response.credentials, let nb = response.notebookData else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de charger la vie scolaire.")
        }

        let absences: [AbsenceItem] = nb.absences.compactMap { a in
            guard let start = parseISO(a.startISO), let end = parseISO(a.endISO) else { return nil }
            return AbsenceItem(
                id: a.id,
                startDate: start,
                endDate: end,
                justified: a.justified,
                hoursMissed: a.hoursMissed,
                minutesMissed: a.minutesMissed,
                reason: a.reason
            )
        }

        let delays: [DelayItem] = nb.delays.compactMap { d in
            guard let date = parseISO(d.dateISO) else { return nil }
            return DelayItem(
                id: d.id,
                date: date,
                minutes: d.minutes,
                justified: d.justified,
                reason: d.reason
            )
        }

        let observations: [ObservationItem] = nb.observations.compactMap { o in
            guard let date = parseISO(o.dateISO) else { return nil }
            return ObservationItem(
                id: o.id,
                date: date,
                name: o.name,
                subject: o.subject,
                reason: o.reason
            )
        }

        let snapshot = NotebookSnapshot(
            periods: response.periods ?? [],
            selectedPeriodID: response.selectedPeriodID,
            absences: absences,
            delays: delays,
            observations: observations
        )
        return (updated, snapshot)
    }

    func fetchMessages(credentials: SavedCredentials) async throws -> (SavedCredentials, MessagesSnapshot) {
        let response = try await sendRequest(BridgeCredentialsRequest(action: "messages", credentials: credentials))
        guard response.ok, let updated = response.credentials else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de charger les messages.")
        }

        let discussions: [DiscussionSummary] = (response.discussions ?? []).compactMap { d in
            guard let date = parseISO(d.dateISO) else { return nil }
            return DiscussionSummary(
                id: d.id,
                subject: d.subject,
                creator: d.creator,
                date: date,
                unreadCount: d.unreadCount,
                messageCount: d.messageCount,
                closed: d.closed
            )
        }

        let news: [NewsEntry] = (response.news ?? []).compactMap { n in
            guard let date = parseISO(n.dateISO) else { return nil }
            return NewsEntry(
                id: n.id,
                title: n.title,
                author: n.author,
                category: n.category,
                date: date,
                read: n.read,
                content: n.content,
                attachments: n.attachments ?? []
            )
        }

        return (updated, MessagesSnapshot(discussions: discussions, news: news))
    }

    func fetchDiscussionMessages(credentials: SavedCredentials, discussionID: String) async throws -> [DiscussionMessageItem] {
        let response = try await sendRequest(
            BridgeDiscussionMessagesRequest(credentials: credentials, discussionID: discussionID)
        )
        guard response.ok else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de lire la discussion.")
        }
        return (response.messages ?? []).compactMap { m in
            guard let date = parseISO(m.dateISO) else { return nil }
            return DiscussionMessageItem(
                id: m.id,
                author: m.author,
                isMe: m.isMe,
                date: date,
                content: m.content,
                attachments: m.attachments ?? []
            )
        }
    }

    func sendDiscussionMessage(credentials: SavedCredentials, discussionID: String, content: String) async throws {
        let response = try await sendRequest(
            BridgeDiscussionSendRequest(credentials: credentials, discussionID: discussionID, content: content)
        )
        guard response.ok else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible d'envoyer le message.")
        }
    }

    func markNewsRead(credentials: SavedCredentials, newsID: String) async throws {
        let response = try await sendRequest(
            BridgeNewsReadRequest(credentials: credentials, newsID: newsID)
        )
        guard response.ok else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de marquer comme lu.")
        }
    }

    func fetchMenus(credentials: SavedCredentials, date: Date) async throws -> (SavedCredentials, MenusSnapshot) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let response = try await sendRequest(
            BridgeMenusRequest(credentials: credentials, dateISO: iso.string(from: date))
        )
        guard response.ok, let updated = response.credentials else {
            throw PronoteClientError.authenticationFailed(response.error ?? "Impossible de charger le menu de la cantine.")
        }
        let days: [MenuDayItem] = (response.menusData?.days ?? []).compactMap { d in
            guard let date = parseISO(d.dateISO) else { return nil }
            return MenuDayItem(id: d.id, date: date, lunch: d.lunch, dinner: d.dinner)
        }.sorted { $0.date < $1.date }

        return (updated, MenusSnapshot(days: days))
    }

    func logout() async {
        guard let bridge else { return }
        _ = try? await sendRequest(BridgeLogoutRequest())
        await MainActor.run {
            bridge.reset()
        }
        self.bridge = nil
    }

    private func parseISO(_ value: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: value) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    private func sendRequest<T: Encodable>(_ payload: T) async throws -> BridgeResponse {
        let payloadData = try JSONEncoder().encode(payload)
        guard let jsonString = String(data: payloadData, encoding: .utf8) else {
            throw PronoteClientError.invalidResponse
        }

        let currentBridge = await getOrCreateBridge()

        let responseString: String
        do {
            responseString = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    try await currentBridge.executeRequest(jsonString: jsonString)
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                    throw PronoteClientError.requestTimedOut
                }

                guard let first = try await group.next() else {
                    throw PronoteClientError.invalidResponse
                }
                group.cancelAll()
                return first
            }
        } catch PronoteClientError.requestTimedOut {
            await MainActor.run {
                currentBridge.reset()
            }
            throw PronoteClientError.requestTimedOut
        }

        guard let responseData = responseString.data(using: .utf8) else {
            throw PronoteClientError.invalidResponse
        }

        do {
            return try JSONDecoder().decode(BridgeResponse.self, from: responseData)
        } catch {
            throw PronoteClientError.invalidResponse
        }
    }
}

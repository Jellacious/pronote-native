import Darwin
import Foundation
import SwiftUI
import WidgetKit

struct WidgetCourseItem: Codable, Identifiable, Sendable {
    let id: String
    let subject: String
    let room: String?
    let teacher: String?
    let startDate: Date
    let endDate: Date
    let colorHex: String?
    let isCancelled: Bool

    var displayColor: Color {
        Color(widgetHex: colorHex) ?? .accentColor
    }

    var timeRangeString: String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return "\(df.string(from: startDate)) – \(df.string(from: endDate))"
    }
}

struct WidgetAssignmentItem: Codable, Identifiable, Sendable {
    let id: String
    let subject: String
    let description: String
    let deadline: Date
    let done: Bool
    let colorHex: String?

    var displayColor: Color {
        Color(widgetHex: colorHex) ?? .accentColor
    }
}

struct WidgetGradeItem: Codable, Identifiable, Sendable {
    let id: String
    let subject: String
    let valueDisplay: String
    let outOfDisplay: String
    let comment: String?
    let date: Date
    let colorHex: String?
    let coefficient: Double

    var displayColor: Color {
        Color(widgetHex: colorHex) ?? .accentColor
    }
}

struct WidgetSnapshot: Codable, Sendable {
    let updatedAt: Date
    let studentName: String?
    let courses: [WidgetCourseItem]
    let assignments: [WidgetAssignmentItem]
    let overallAverage: String?
    let classAverage: String?
    let grades: [WidgetGradeItem]

    init(
        updatedAt: Date,
        studentName: String?,
        courses: [WidgetCourseItem],
        assignments: [WidgetAssignmentItem],
        overallAverage: String? = nil,
        classAverage: String? = nil,
        grades: [WidgetGradeItem] = []
    ) {
        self.updatedAt = updatedAt
        self.studentName = studentName
        self.courses = courses
        self.assignments = assignments
        self.overallAverage = overallAverage
        self.classAverage = classAverage
        self.grades = grades
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        studentName = try container.decodeIfPresent(String.self, forKey: .studentName)
        courses = try container.decodeIfPresent([WidgetCourseItem].self, forKey: .courses) ?? []
        assignments = try container.decodeIfPresent([WidgetAssignmentItem].self, forKey: .assignments) ?? []
        overallAverage = try container.decodeIfPresent(String.self, forKey: .overallAverage)
        classAverage = try container.decodeIfPresent(String.self, forKey: .classAverage)
        grades = try container.decodeIfPresent([WidgetGradeItem].self, forKey: .grades) ?? []
    }
}

enum WidgetSnapshotStore {
    static let widgetBundleID = "com.pronote.native.widget"
    private static let fileName = "widget-snapshot.json"

    private static var realHomeDirectory: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private static var sharedDirectoryURL: URL {
        realHomeDirectory
            .appendingPathComponent("Library/Application Support/PronoteNative", isDirectory: true)
    }

    private static var snapshotURL: URL {
        sharedDirectoryURL.appendingPathComponent(fileName)
    }

    static func saveFromMainApp(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let dir = sharedDirectoryURL
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let url = snapshotURL
        do {
            try data.write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Ignore write errors
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func clearFromMainApp() {
        try? FileManager.default.removeItem(at: snapshotURL)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func loadFromWidget() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL),
              let decoded = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return nil
        }
        return decoded
    }
}

private extension Color {
    init?(widgetHex: String?) {
        guard var cleaned = widgetHex?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else {
            return nil
        }
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

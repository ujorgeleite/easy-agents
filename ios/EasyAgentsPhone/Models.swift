import Foundation
import SwiftUI

/// The queue as the Mac sends it (`GET /v1/state`). Display text comes ready from the Mac.
struct MacState: Decodable {
    let mac: String
    let updatedAt: Double
    let approveFromPhone: Bool?
    let items: [SessionItem]
    let usage: Usage?

    struct Usage: Decodable {
        let fiveHour: Window?
        let sevenDay: Window?
    }

    struct Window: Decodable {
        let used: Double
        let resetsAt: Double?
    }
}

struct SessionItem: Decodable, Identifiable {
    let id: String
    let group: String
    let groupTitle: String
    let name: String
    let project: String
    let origin: String
    let since: Double
    let reason: String
    let isLive: Bool
    let asksQuestion: Bool
    let toolCount: Int
    let filesChanged: Int
    let lastParagraph: String?
    let lastPrompt: String?
    let liveLine: String?
    let turnStartedAt: Double?
    let contextPercentage: Double?
    let activity: Activity?
    let tasks: Tasks?
    let permission: Permission?
    let canMessage: Bool

    struct Activity: Decodable {
        let verb: String
        let detail: String?
        let running: Bool
        let since: Double
    }

    struct Tasks: Decodable {
        let done: Int
        let total: Int
        let position: Int
        let steps: [Step]

        var current: Step? { steps.first { $0.state == "current" } }
        var next: Step? {
            let start = steps.firstIndex { $0.state == "current" }.map { $0 + 1 } ?? 0
            return steps[start...].first { $0.state == "pending" }
        }
    }

    struct Step: Decodable {
        let title: String
        let activeTitle: String
        let state: String
    }

    struct Permission: Decodable {
        let tool: String?
        let detail: String?
        let answerable: Bool
    }

    var sinceDate: Date { Date(timeIntervalSince1970: since) }
}

/// The groups the phone shows, in the queue's order, with their colors.
enum QueueGroups {
    static let order = ["waiting", "working", "ready", "open"]
    static let tiles = ["waiting", "working", "ready"]

    static func color(_ group: String) -> Color {
        switch group {
        case "waiting": return .orange
        case "working": return .blue
        case "ready": return .green
        default: return .gray
        }
    }

    static func shortTitle(_ group: String) -> String {
        switch group {
        case "waiting": return L("Waiting", "Esperando")
        case "working": return L("Working", "Em andamento")
        case "ready": return L("Ready", "Pronto")
        default: return L("Open", "Em aberto")
        }
    }
}

enum TimeText {
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return L("now", "agora") }
        if s < 3600 { return L("\(Int(s / 60)) min ago", "há \(Int(s / 60)) min") }
        if s < 86400 { return L("\(Int(s / 3600)) h ago", "há \(Int(s / 3600)) h") }
        return L("\(Int(s / 86400)) d ago", "há \(Int(s / 86400)) d")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        return "\(s / 3600) h \(String(format: "%02d", (s % 3600) / 60))"
    }

    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

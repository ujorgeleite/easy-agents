import LocalAuthentication
import SwiftUI

/// One session: what it is doing, every step, Claude's last words, the permission to answer
/// (Face ID to allow), and a field to send it a message through the Mac.
struct SessionView: View {
    let sessionId: String
    @EnvironmentObject var connection: MacConnection
    @State private var text = ""
    @State private var sending = false
    @State private var note: (text: String, ok: Bool)?

    private var item: SessionItem? { connection.state?.items.first { $0.id == sessionId } }

    var body: some View {
        ScrollView {
            if let item = item {
                VStack(alignment: .leading, spacing: 16) {
                    header(item)
                    if let permission = item.permission { permissionBox(item, permission) }
                    else if item.group == "waiting", let question = item.lastParagraph { questionBox(question) }
                    if let activity = item.activity, item.group == "working" { activityRow(activity) }
                    if let tasks = item.tasks, !tasks.steps.isEmpty { stepsList(tasks) }
                    if let line = item.liveLine ?? (item.group == "ready" ? item.lastParagraph : nil) {
                        Text("“\(line)”").italic().foregroundStyle(.secondary)
                    }
                }
                .padding(16)
            } else {
                Text(L("This session left the queue.", "Esta sessão saiu da fila."))
                    .foregroundStyle(.secondary)
                    .padding(.top, 60)
            }
        }
        .background(Color(red: 0.055, green: 0.063, blue: 0.075))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let item = item, item.canMessage { messageBar(item) }
        }
    }

    private func header(_ item: SessionItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(QueueGroups.color(item.group)).frame(width: 7, height: 7)
                Text(item.groupTitle).fontWeight(.semibold).foregroundStyle(QueueGroups.color(item.group))
                Text("· \(item.origin) · \(item.project)").foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.caption)
            Text(item.name).font(.title2.bold())
            let stats = [
                item.turnStartedAt.map { "⏱ " + TimeText.duration(Date().timeIntervalSince1970 - $0) },
                item.toolCount > 0 ? L("\(item.toolCount) actions", "\(item.toolCount) ações") : nil,
                item.filesChanged > 0 ? L("\(item.filesChanged) files", "\(item.filesChanged) arquivos") : nil,
                item.contextPercentage.map { L("context \(Int($0))%", "contexto \(Int($0))%") },
            ].compactMap { $0 }
            if !stats.isEmpty {
                Text(stats.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func activityRow(_ activity: SessionItem.Activity) -> some View {
        HStack(spacing: 8) {
            Text(L("Now", "Agora")).fontWeight(.bold).foregroundStyle(.blue)
            Text(activity.verb)
            if let detail = activity.detail { Text(detail).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            Text(TimeText.duration(Date().timeIntervalSince1970 - activity.since)).foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(12)
        .background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
    }

    private func stepsList(_ tasks: SessionItem.Tasks) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Step \(tasks.position) of \(tasks.total)", "Etapa \(tasks.position) de \(tasks.total)"))
                    .foregroundStyle(.blue)
                Spacer()
                Text(L("\(tasks.done) done", "\(tasks.done) prontas")).foregroundStyle(.green)
            }
            .font(.caption.weight(.semibold))
            .padding(.bottom, 6)
            ForEach(Array(tasks.steps.enumerated()), id: \.offset) { _, step in
                HStack(spacing: 10) {
                    switch step.state {
                    case "done":
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case "current":
                        Image(systemName: "circle.circle.fill").foregroundStyle(.blue)
                    default:
                        Image(systemName: "circle").foregroundStyle(.secondary)
                    }
                    Text(step.state == "current" ? step.activeTitle : step.title)
                        .fontWeight(step.state == "current" ? .bold : .regular)
                        .foregroundStyle(step.state == "done" ? .secondary : .primary)
                }
                .font(.subheadline)
                .padding(.vertical, 6)
            }
        }
        .padding(12)
        .background(Color(red: 0.106, green: 0.118, blue: 0.141), in: RoundedRectangle(cornerRadius: 16))
    }

    private func questionBox(_ question: String) -> some View {
        (Text(L("Question: ", "Pergunta: ")).fontWeight(.bold) + Text(question))
            .font(.subheadline)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }

    private func permissionBox(_ item: SessionItem, _ permission: SessionItem.Permission) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Permission", "Permissão")).font(.caption.weight(.bold)).foregroundStyle(.orange)
            Text([permission.tool, permission.detail].compactMap { $0 }.joined(separator: " · "))
                .font(.system(.subheadline, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            if permission.answerable {
                Button {
                    Task { await allowWithFaceID(item) }
                } label: {
                    Label(L("Allow with Face ID", "Permitir com Face ID"), systemImage: "faceid")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent).tint(.green)
                Button {
                    Task { await answer(item, allow: false) }
                } label: {
                    Text(L("Deny", "Negar")).font(.headline).frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(.bordered).tint(.orange)
            } else {
                Text(connection.state?.approveFromPhone == false
                     ? L("Turn on \"Allow or deny permissions from the widget\" on the Mac to answer from here.",
                         "Ligue \"Permitir ou negar permissões pelo widget\" no Mac para responder daqui.")
                     : L("This prompt is now answered on the Mac.", "Este pedido agora se responde no Mac."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let note = note {
                Text(note.text).font(.footnote).foregroundStyle(note.ok ? .green : .orange)
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }

    private func messageBar(_ item: SessionItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let note = note, item.permission == nil {
                Text(note.text).font(.caption).foregroundStyle(note.ok ? .green : .orange)
            }
            HStack(spacing: 8) {
                TextField(placeholder(item), text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                Button {
                    let message = text
                    text = ""
                    sending = true
                    Task {
                        let result = await connection.send(message, to: item.id)
                        sending = false
                        note = (result.message, result.ok)
                        if !result.ok && text.isEmpty { text = message }
                    }
                } label: {
                    Image(systemName: sending ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 32))
                }
                .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func placeholder(_ item: SessionItem) -> String {
        if !item.isLive { return L("Continue it in the background…", "Continuar em background…") }
        if item.asksQuestion { return L("Answer Claude…", "Responder ao Claude…") }
        if item.group == "working" { return L("Note for Claude (read between steps)…", "Recado pro Claude (lido entre passos)…") }
        return L("Next prompt…", "Próximo prompt…")
    }

    private func allowWithFaceID(_ item: SessionItem) async {
        let context = LAContext()
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                      localizedReason: L("Allow this command", "Permitir este comando"))
            if ok { await answer(item, allow: true) }
        } catch {
            note = (L("Not confirmed.", "Não confirmado."), false)
        }
    }

    private func answer(_ item: SessionItem, allow: Bool) async {
        let result = await connection.decide(item.id, allow: allow)
        note = (result.ok ? (allow ? L("Allowed ✓", "Permitido ✓") : L("Denied", "Negado")) : result.message, result.ok)
    }
}

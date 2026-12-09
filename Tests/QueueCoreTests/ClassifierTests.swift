import XCTest
@testable import QueueCore

final class ClassifierTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_796_856_000) // 2026-12-09 23:40 CET

    func agent(_ json: String) throws -> AgentEntry {
        try JSONDecoder().decode(AgentEntry.self, from: Data(json.utf8))
    }

    func hook(_ json: String) throws -> HookState {
        try JSONDecoder().decode(HookState.self, from: Data(json.utf8))
    }

    func testQuestionDetection() {
        XCTAssertTrue(Classifier.isQuestion("Listei os arquivos.\n\nQual arquivo você quer que eu leia?"))
        XCTAssertTrue(Classifier.isQuestion("Fiz o plano. Quer que eu siga para a implementação."))
        XCTAssertFalse(Classifier.isQuestion("Rodei o `date`.\n\nOu seja, quarta-feira às 23:39."))
        // A question in an earlier paragraph does not count.
        XCTAssertFalse(Classifier.isQuestion("Por que falhou? Achei o motivo.\n\nCorrigi e os testes passam."))
        XCTAssertFalse(Classifier.isQuestion(nil))
    }

    func testDesktopQuestionIsWaiting() throws {
        let a = try agent(#"{"pid":1,"cwd":"/r","kind":"interactive","sessionId":"s1","name":"Listagem","status":"idle"}"#)
        let h = try hook(#"{"session_id":"s1","state":"stopped","state_since":1796855900,"last_event_at":1796855900,"last_message":"Qual arquivo você quer que eu leia?","origin":{"CLAUDE_CODE_ENTRYPOINT":"claude-desktop","__CFBundleIdentifier":"com.anthropic.claudefordesktop","ancestry":["claude","disclaimer","Claude"]}}"#)
        XCTAssertEqual(Classifier.classify(agent: a, hook: h, now: now).group, .waiting)
        XCTAssertEqual(Classifier.origin(hook: h.origin, agent: a), .desktop)
    }

    func testFinishedTurnIsReady() throws {
        let h = try hook(#"{"session_id":"s2","state":"stopped","state_since":1796855900,"last_event_at":1796855900,"last_message":"Rodei o date e ele retornou 23:39."}"#)
        XCTAssertEqual(Classifier.classify(agent: nil, hook: h, now: now).group, .ready)
    }

    func testPermissionFromClaudeAgentsWins() throws {
        let a = try agent(#"{"pid":2,"cwd":"/r","kind":"interactive","sessionId":"s3","status":"waiting","waitingFor":"permission prompt"}"#)
        let h = try hook(#"{"session_id":"s3","state":"working","state_since":1796855990,"last_event_at":1796855990}"#)
        let verdict = Classifier.classify(agent: a, hook: h, now: now)
        XCTAssertEqual(verdict.group, .waiting)
        XCTAssertTrue(verdict.reason.contains("permission prompt"))
    }

    func testOldBlockedBackgroundGoesToOpen() throws {
        let a = try agent(#"{"id":"54444d1d","cwd":"/p","kind":"background","startedAt":1786044676831,"sessionId":"54444d1d-c4ec","state":"blocked"}"#)
        XCTAssertEqual(Classifier.classify(agent: a, hook: nil, now: now).group, .open)
    }

    func testIdleWithoutHookHasNoData() throws {
        let a = try agent(#"{"pid":3,"cwd":"/r","kind":"interactive","sessionId":"s4","status":"idle"}"#)
        XCTAssertEqual(Classifier.classify(agent: a, hook: nil, now: now).group, .noData)
    }

    func testClosedMidTurnIsOpen() throws {
        let h = try hook(#"{"session_id":"s5","state":"ended","state_before_end":"working","state_since":1796855000,"last_event_at":1796855000}"#)
        XCTAssertEqual(Classifier.classify(agent: nil, hook: h, now: now).group, .open)
    }

    func testDismissedComesBackOnNewState() throws {
        let a = try agent(#"{"pid":1,"cwd":"/r","kind":"interactive","sessionId":"s6","status":"idle"}"#)
        var h = try hook(#"{"session_id":"s6","state":"stopped","state_since":1796855900,"last_event_at":1796855900,"last_message":"Pronto."}"#)
        let dismissed = ["s6": 1796855900.0]
        XCTAssertTrue(QueueBuilder.build(agents: [a], hooks: ["s6": h], dismissed: dismissed, now: now).isEmpty)
        h.stateSince = 1796855950
        h.lastMessage = "Terminei. Posso seguir para o próximo?"
        let items = QueueBuilder.build(agents: [a], hooks: ["s6": h], dismissed: dismissed, now: now)
        XCTAssertEqual(items.first?.group, .waiting)
    }

    func testDismissSurvivesDateRoundTrip() throws {
        // The August background session: only `claude agents` data, fractional start time.
        let a = try agent(#"{"id":"54444d1d","cwd":"/p","kind":"background","startedAt":1786044676831,"sessionId":"bg1","state":"blocked"}"#)
        let first = QueueBuilder.build(agents: [a], hooks: [:], dismissed: [:], now: now)
        XCTAssertEqual(first.count, 1)
        // What DismissStore saves: the item's `since`, through Date.
        let saved = first[0].since.timeIntervalSince1970
        XCTAssertTrue(QueueBuilder.build(agents: [a], hooks: [:], dismissed: ["bg1": saved], now: now).isEmpty)
    }

    func testDismissStoreKeepsOldSessions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fila-test-\(UUID().uuidString)")
        setenv("FILA_HOME", dir.path, 1)
        defer { unsetenv("FILA_HOME"); try? FileManager.default.removeItem(at: dir) }
        // A session that entered its state in August must stay dismissed in December.
        let august = Date(timeIntervalSince1970: 1_786_044_676.831)
        DismissStore.dismiss("bg1", since: august)
        XCTAssertEqual(DismissStore.load()["bg1"], august.timeIntervalSince1970)
    }

    func testProjectLabelForWorktree() {
        XCTAssertEqual(
            Classifier.projectLabel(cwd: "/Users/x/sources/monorepo_multiprojects/.claude/worktrees/crie-seu-atleta"),
            "monorepo_multiprojects · worktree crie-seu-atleta")
    }

    func testRealClaudeAgentsOutputDecodes() throws {
        let json = #"""
        [{"id":"54444d1d","cwd":"/Users/u/sources/projects/proposal-generator","kind":"background","startedAt":1786044676831,"sessionId":"54444d1d-c4ec-4e13-809e-e0eb2535189e","name":"Setup React project","state":"blocked"},
         {"pid":94973,"cwd":"/Users/u/sources/monorepo_3/monorepo_multiprojects","kind":"interactive","startedAt":1796482835077,"sessionId":"59ad7719-54e8-4ba3-ad39-c2dd49abf553","name":"Orquestrador térmico","status":"idle"}]
        """#
        let entries = try JSONDecoder().decode([AgentEntry].self, from: Data(json.utf8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[1].pid, 94973)
    }
}

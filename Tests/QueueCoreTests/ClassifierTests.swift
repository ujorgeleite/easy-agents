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
        XCTAssertTrue(Classifier.isQuestion("Done.\n\nWant me to open a PR."))
        XCTAssertFalse(Classifier.isQuestion("Rodei o `date`.\n\nOu seja, quarta-feira às 23:39."))
        // A question in an earlier paragraph does not count.
        XCTAssertFalse(Classifier.isQuestion("Por que falhou? Achei o motivo.\n\nCorrigi e os testes passam."))
        XCTAssertFalse(Classifier.isQuestion(nil))
    }

    func testDesktopQuestionIsWaiting() throws {
        let a = try agent(#"{"pid":1,"cwd":"/r","kind":"interactive","sessionId":"s1","name":"Listagem","status":"idle"}"#)
        let h = try hook(#"{"session_id":"s1","state":"stopped","state_since":1796855900,"last_event_at":1796855900,"last_message":"Qual arquivo você quer que eu leia?","origin":{"CLAUDE_CODE_ENTRYPOINT":"claude-desktop","__CFBundleIdentifier":"com.anthropic.claudefordesktop","ancestry":["claude","disclaimer","Claude"]}}"#)
        let verdict = Classifier.classify(agent: a, hook: h, now: now)
        XCTAssertEqual(verdict.group, .waiting)
        XCTAssertEqual(verdict.reason, .asksQuestion)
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
        XCTAssertEqual(verdict.reason, .openPrompt("permission prompt"))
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
        let a = try agent(#"{"id":"54444d1d","cwd":"/p","kind":"background","startedAt":1786044676831,"sessionId":"bg1","state":"blocked"}"#)
        let first = QueueBuilder.build(agents: [a], hooks: [:], dismissed: [:], now: now)
        XCTAssertEqual(first.count, 1)
        let saved = first[0].since.timeIntervalSince1970
        XCTAssertTrue(QueueBuilder.build(agents: [a], hooks: [:], dismissed: ["bg1": saved], now: now).isEmpty)
    }

    func testDismissStoreKeepsOldSessions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("easy-agents-test-\(UUID().uuidString)")
        setenv("EASY_AGENTS_HOME", dir.path, 1)
        defer { unsetenv("EASY_AGENTS_HOME"); try? FileManager.default.removeItem(at: dir) }
        let august = Date(timeIntervalSince1970: 1_786_044_676.831)
        DismissStore.dismiss("bg1", since: august)
        XCTAssertEqual(DismissStore.load()["bg1"], august.timeIntervalSince1970)
    }

    func testLiveProgressFromHook() throws {
        let h = try hook(#"""
        {"session_id":"s7","state":"working","state_since":1796855900,"last_event_at":1796855990,
         "socket":"/tmp/cc-socks-501/s7.sock",
         "activity":{"tool":"Bash","detail":"npm test -- serve","started_at":1796855980,"running":true},
         "turn":{"started_at":1796855600,"tool_count":23,"files":["a.ts","b.ts","c.ts"],"subagents":1},
         "tasks":[{"id":"1","subject":"Ler","status":"completed"},{"id":"2","subject":"Ajustar","status":"in_progress","active_form":"Ajustando a curva"},{"id":"3","subject":"Testar","status":"pending"}]}
        """#)
        let items = QueueBuilder.build(agents: [], hooks: ["s7": h], dismissed: [:], now: now,
                                       statusLines: ["s7": SessionStatusLine(contextPercentage: 62, model: "Opus")],
                                       liveLines: ["s7": "Agora ajusto a curva do saque."])
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.group, .working)
        XCTAssertEqual(item.activity?.tool, "Bash")
        XCTAssertEqual(item.activity?.running, true)
        let tasks = try XCTUnwrap(item.tasks)
        XCTAssertEqual(tasks.done, 1)
        XCTAssertEqual(tasks.total, 3)
        XCTAssertEqual(tasks.current, "Ajustando a curva")
        XCTAssertEqual(tasks.steps, [
            TaskStep(title: "Ler", state: .done),
            TaskStep(title: "Ajustar", activeTitle: "Ajustando a curva", state: .current),
            TaskStep(title: "Testar", state: .pending),
        ])
        XCTAssertEqual(tasks.position, 2)
        XCTAssertEqual(tasks.next?.title, "Testar")
        XCTAssertEqual(item.toolCount, 23)
        XCTAssertEqual(item.filesChanged, 3)
        XCTAssertEqual(item.subagents, 1)
        XCTAssertEqual(item.liveLine, "Agora ajusto a curva do saque.")
        XCTAssertEqual(item.contextPercentage, 62)
        XCTAssertEqual(item.socketPath, "/tmp/cc-socks-501/s7.sock")
        XCTAssertFalse(item.isQuiet(now: now))
    }

    func testPendingPermissionReachesTheItem() throws {
        let h = try hook(#"{"session_id":"s8","state":"waiting","waiting_for":"permission","waiting_detail":"Bash: npm run db:migrate","state_since":1796855990,"last_event_at":1796855990,"permission":{"id":"abc123","tool":"Bash","detail":"npm run db:migrate","at":1796855990}}"#)
        let item = try XCTUnwrap(QueueBuilder.build(agents: [], hooks: ["s8": h], dismissed: [:], now: now).first)
        let permission = try XCTUnwrap(item.permission)
        XCTAssertEqual(permission.requestId, "abc123")
        XCTAssertFalse(item.asksQuestion)
        // The hook waits 55 s: answerable at +10 s, not at +60 s.
        let asked = Date(timeIntervalSince1970: 1796855990)
        XCTAssertTrue(permission.isAnswerable(now: asked.addingTimeInterval(10), wait: 55))
        XCTAssertFalse(permission.isAnswerable(now: asked.addingTimeInterval(60), wait: 55))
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

final class UsageTests: XCTestCase {
    func testPaceReachesFullBeforeReset() {
        let now = Date(timeIntervalSince1970: 10_000)
        let window = UsageWindow(usedPercentage: 72, resetsAt: 10_000 + 2 * 3600)
        // +20 points in the last 20 minutes: 60 points per hour, full in 28 min.
        let samples = [UsageSample(t: 8_800, five: 52, fiveResets: window.resetsAt),
                       UsageSample(t: 10_000, five: 72, fiveResets: window.resetsAt)]
        let pace = UsagePace.estimate(window: window, samples: samples, now: now)
        XCTAssertNotNil(pace)
        XCTAssertEqual(pace?.perHour ?? 0, 60, accuracy: 0.01)
        XCTAssertEqual(pace?.reachesFull.timeIntervalSince(now) ?? 0, 28 * 60, accuracy: 1)
        XCTAssertEqual(pace?.beforeReset, true)
    }

    func testNoPaceWhenFlatOrAcrossReset() {
        let now = Date(timeIntervalSince1970: 10_000)
        let window = UsageWindow(usedPercentage: 10, resetsAt: 20_000)
        let flat = [UsageSample(t: 9_000, five: 10, fiveResets: 20_000), UsageSample(t: 10_000, five: 10, fiveResets: 20_000)]
        XCTAssertNil(UsagePace.estimate(window: window, samples: flat, now: now))
        let otherWindow = [UsageSample(t: 9_000, five: 90, fiveResets: 2_000), UsageSample(t: 10_000, five: 10, fiveResets: 20_000)]
        XCTAssertNil(UsagePace.estimate(window: window, samples: otherWindow, now: now))
    }

    func testSnapshotDropsResetWindows() throws {
        let json = #"{"five_hour":{"used_percentage":72,"resets_at":100},"seven_day":{"used_percentage":41,"resets_at":9999999999},"updated_at":50}"#
        let snapshot = try JSONDecoder().decode(UsageSnapshot.self, from: Data(json.utf8))
        let current = snapshot.current(now: Date(timeIntervalSince1970: 200))
        XCTAssertNil(current.fiveHour)
        XCTAssertEqual(current.sevenDay?.usedPercentage, 41)
    }

    func testLastSentence() {
        XCTAssertEqual(TranscriptReader.lastSentence(of: "Primeiro parágrafo.\n\nOs testes passaram.\nAgora ajusto."),
                       "Os testes passaram. Agora ajusto.")
    }

    func testWireLineIsOneJSONLine() throws {
        let line = MessageSender.wireLine(text: "divisões, com\nplayoffs")
        XCTAssertTrue(line.hasSuffix("\n"))
        XCTAssertEqual(line.filter { $0 == "\n" }.count, 1)
        let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        XCTAssertEqual(object?["type"] as? String, "user")
        let message = object?["message"] as? [String: String]
        XCTAssertEqual(message?["role"], "user")
        XCTAssertEqual(message?["content"], "divisões, com\nplayoffs")
    }

    func testTaskPositionWithoutAStepInProgress() {
        let steps = [TaskStep(title: "A", state: .done), TaskStep(title: "B", state: .pending),
                     TaskStep(title: "C", state: .pending)]
        let progress = TaskProgress(done: 1, total: 3, current: nil, steps: steps)
        XCTAssertEqual(progress.position, 2)
        XCTAssertEqual(progress.next?.title, "B")
        XCTAssertFalse(progress.finished)
        let all = TaskProgress(done: 2, total: 2, current: nil,
                               steps: [TaskStep(title: "A", state: .done), TaskStep(title: "B", state: .done)])
        XCTAssertEqual(all.position, 2)
        XCTAssertNil(all.next)
        XCTAssertTrue(all.finished)
    }

    func testRefusalDetection() {
        XCTAssertTrue(MessageSender.looksLikeRefusal("{\"type\":\"error\",\"message\":\"Unauthorized\"}"))
        XCTAssertFalse(MessageSender.looksLikeRefusal("{\"type\":\"system\",\"subtype\":\"alive_before_init\"}"))
    }
}

import Foundation
@preconcurrency import GRDB
import Testing

@testable import EasyFlow

@Suite("Workspace recovery and isolation")
@MainActor
struct WorkspaceReliabilityTests {
  @Test("A previous submission cannot close the next task composer")
  func taskSession() async throws {
    let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
    let model = AppShellViewModel(repository: repo)
    model.beginNewTaskCreation()
    model.newTaskTitle = "A"
    model.createMainTask()
    model.createMainTask()
    model.cancelNewTaskCreation()
    model.beginNewTaskCreation()
    model.newTaskTitle = "B"
    #expect(await model.flushPendingWrites())
    #expect(model.isCreatingTask && model.newTaskTitle == "B")
    #expect(try await repo.snapshot().activeTasks.map(\.title) == ["A"])
  }

  @Test("Failed edits block quit until retried or superseded")
  func recoverEdits() async throws {
    let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
    let model = AppShellViewModel(repository: repo)
    let id = UUID()
    model.createStep(mainTaskID: id, title: "Remember this")
    model.updateMainTask(id: id, description: "Older")
    #expect(!(await model.flushPendingWrites()))
    #expect(model.unsavedChange == "New step")
    _ = try await repo.createMainTask(title: "Parent", effort: .one, id: id)
    model.createStep(mainTaskID: id, title: "Second")
    model.retryFailedWrite()
    model.updateMainTask(id: id, description: "Newer")
    #expect(await model.flushPendingWrites())
    let snapshot = try await repo.snapshot()
    #expect(snapshot.activeTasks.first?.taskDescription == "Newer")
    #expect(snapshot.stepsByTask[id]?.map(\.title) == ["Second", "Remember this"])
    #expect(model.unsavedChange == nil)
  }

  @Test("UI projection omits completed children while storage retains them")
  func activeChildren() async throws {
    let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
    let parent = try await repo.createMainTask(title: "Parent", effort: .two)
    let note = try #require(try await repo.commitDraft(body: "Owned", revision: UUID()))
    try await repo.moveQuickNote(id: note.id, to: parent.id)
    _ = try await repo.createStep(mainTaskID: parent.id, title: "Child")
    try await repo.completeMainTask(id: parent.id)
    _ = try await repo.commitDraft(body: "Inbox", revision: UUID())
    let stream = await repo.observe()
    var iterator = stream.makeAsyncIterator()
    let next = try await iterator.next()
    let visible = try #require(next)
    #expect(visible.stepsByTask.isEmpty && visible.attachedNotesByTask.isEmpty)
    #expect(visible.quickNotes.map(\.body) == ["Inbox"])
    #expect(visible.recentlyCompleted.first?.id == parent.id)
    let stored = try await repo.snapshot()
    #expect(stored.stepsByTask[parent.id]?.count == 1)
    #expect(stored.attachedNotesByTask[parent.id]?.first?.id == note.id)
  }

  @Test("Unchanged titles preserve timestamps and stale sync cannot clobber new edits")
  func titleBaseline() async throws {
    let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
    let task = try await repo.createMainTask(title: "Original", effort: .one)
    let before = try await repo.snapshot()
    let renamed = try await repo.updateMainTask(id: task.id, title: " Original ")
    #expect(!renamed)
    #expect(try await repo.snapshot().activeTasks.first?.updatedAt == before.activeTasks.first?.updatedAt)
    try await repo.updateMainTask(id: task.id, title: "Edited")
    try await repo.applyExternalCore(taskID: task.id, title: "Remote", isCompleted: false,
      calendarItemIdentifier: "mapped", externalIdentifier: nil, externalModifiedAt: nil, expected: task)
    #expect(try await repo.snapshot().activeTasks.first?.title == "Edited")
    #expect(try await repo.syncTaskStates().first?.sync?.pendingMutation == .update)
  }

  @Test("A deferred banner click is consumable once, only for an active task")
  func deferredClick() {
    var machine = PanelStateMachine()
    let id = UUID()
    for active in [true, false] {
      _ = machine.handle(.auxiliaryPresentationChanged(true))
      #expect(machine.handle(.openFromReminder(.task(id: id))).isEmpty)
      #expect(machine.takeDeferredReminder(activeIDs: [id]) == nil)
      machine = machine.stabilized(auxiliaryIsPresented: true)
      _ = machine.handle(.auxiliaryPresentationChanged(false))
      let result = machine.takeDeferredReminder(activeIDs: active ? [id] : [])
      #expect(result == (active ? id : nil))
      #expect(machine.takeDeferredReminder(activeIDs: [id]) == nil)
    }
  }
}

extension WorkspaceReliabilityTests {
  @Test("A failed draft clear cannot silently allow termination")
  func captureCommitFailure() async throws {
    let db = try AppDatabase(inMemoryNamed: UUID().uuidString)
    let repo = WorkspaceRepository(database: db)
    let model = AppShellViewModel(repository: repo)
    let revision = UUID()
    try await repo.saveDraft(body: "Stored", revision: revision)
    try await db.queue.write { database in
      try database.execute(sql: """
        CREATE TRIGGER rejectDraftDelete BEFORE DELETE ON quickNoteDraft
        BEGIN SELECT RAISE(ABORT, 'fixture'); END
        """)
    }
    model.start()
    defer { model.stop() }
    for _ in 0..<200 where model.quickNoteDraft != "Stored" {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(model.quickNoteDraft == "Stored")
    model.setQuickNoteDraft("")
    #expect(!(await model.flushPendingWrites()))
    try await db.queue.write { database in
      try database.execute(sql: "DROP TRIGGER rejectDraftDelete")
    }
    #expect(await model.flushPendingWrites())
    #expect(try await repo.snapshot().draft == nil)
  }
}

extension WorkspaceReliabilityTests {
  @Test("A local rename cannot suppress a concurrent remote completion")
  func renameDuringCompletion() async throws {
    let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
    let task = try await repo.createMainTask(title: "Original", effort: .one)
    try await repo.updateMainTask(id: task.id, title: "Edited")
    try await repo.applyExternalCore(taskID: task.id, title: "Original", isCompleted: true,
      calendarItemIdentifier: "mapped", externalIdentifier: nil, externalModifiedAt: nil, expected: task)
    #expect(try await repo.snapshot().recentlyCompleted.first?.title == "Edited")
    #expect(try await repo.syncTaskStates().first?.sync?.pendingMutation == .update)
  }

  @Test("Queued actions cannot hide a note or Step under an inactive parent")
  func staleTaskTarget() async throws {
    let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
    let task = try await repo.createMainTask(title: "Target", effort: .two)
    let note = try #require(try await repo.commitDraft(body: "Inbox", revision: UUID()))
    try await repo.completeMainTask(id: task.id)
    await #expect(throws: WorkspaceError.taskNotFound) {
      try await repo.moveQuickNote(id: note.id, to: task.id)
    }
    try await repo.softDeleteMainTask(id: task.id)
    await #expect(throws: WorkspaceError.taskNotFound) {
      _ = try await repo.createStep(mainTaskID: task.id, title: "Invisible")
    }
    #expect(try await repo.snapshot().quickNotes.first?.id == note.id)
    #expect(try await repo.snapshot().stepsByTask.isEmpty)
  }
}

extension WorkspaceReliabilityTests {
  @Test("A stale discard confirmation cannot discard a replacement edit")
  func staleDiscard() async throws {
    let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
    let model = AppShellViewModel(repository: repo)
    let id = UUID()
    model.updateMainTask(id: id, title: "First")
    #expect(!(await model.flushPendingWrites()))
    let confirmation = try #require(model.unsavedChangeID)
    model.updateMainTask(id: id, title: "Second")
    #expect(!(await model.flushPendingWrites()))
    model.discardFailedWrite(id: confirmation)
    #expect(!(await model.flushPendingWrites()))
    _ = try await repo.createMainTask(title: "Original", effort: .one, id: id)
    model.retryFailedWrite()
    #expect(await model.flushPendingWrites())
    #expect(try await repo.snapshot().activeTasks.first?.title == "Second")
  }
}

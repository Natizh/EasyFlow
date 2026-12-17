import Foundation
@preconcurrency import GRDB

private final class ObservationTokenBox: @unchecked Sendable {
  var token: DatabaseCancellable?
}

actor WorkspaceRepository {
  static let deletedMainTaskRetentionLimit = 5

  private let database: AppDatabase
  nonisolated let attachmentDirectory: URL
  private let attachmentFiles: AttachmentFileStore
  private let now: @Sendable () -> Date

  init(
    database: AppDatabase,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.database = database
    attachmentDirectory = database.attachmentDirectory
    attachmentFiles = AttachmentFileStore(directory: database.attachmentDirectory)
    self.now = now
  }

  func snapshot() throws -> WorkspaceSnapshot {
    try database.queue.read { try Self.fetchSnapshot($0, visibleOnly: false) }
  }

  func observe() -> AsyncThrowingStream<WorkspaceSnapshot, Error> {
    let queue = database.queue
    return AsyncThrowingStream { continuation in
      let box = ObservationTokenBox()
      let observation = ValueObservation.tracking { try Self.fetchSnapshot($0, visibleOnly: true) }
      box.token = observation.start(
        in: queue,
        scheduling: .async(onQueue: .main),
        onError: { error in continuation.finish(throwing: error) },
        onChange: { snapshot in continuation.yield(snapshot) }
      )
      continuation.onTermination = { _ in
        box.token?.cancel()
        box.token = nil
      }
    }
  }

  @discardableResult
  func createMainTask(
    title: String,
    effort: Effort,
    id: UUID = UUID()
  ) throws -> MainTask {
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleanTitle.isEmpty else { throw WorkspaceError.emptyTitle }
    let timestamp = now()

    return try database.queue.write { database in
      let nextIndex = try Self.nextSortIndex(
        in: database,
        table: MainTask.databaseTableName,
        predicate: "deletedAt IS NULL AND completedAt IS NULL"
      )
      var task = MainTask(
        id: id,
        reminderIdentifier: nil,
        title: cleanTitle,
        effort: effort,
        sortIndex: nextIndex,
        taskDescription: "",
        textColor: nil,
        highlightColor: nil,
        isUnderlined: false,
        createdAt: timestamp,
        updatedAt: timestamp,
        completedAt: nil,
        deletedAt: nil
      )
      try task.insert(database)
      try Self.markPending(
        database,
        taskID: task.id,
        origin: .local,
        mutation: .create,
        timestamp: timestamp
      )
      return task
    }
  }

  @discardableResult
  func updateMainTask(
    id: UUID,
    title: String? = nil,
    effort: Effort? = nil,
    description: String? = nil,
    descriptionAttributes: RichTextAttributes? = nil,
    style: ItemStyle? = nil
  ) throws -> Bool {
    try database.queue.write { database in
      guard var task = try MainTask.fetchOne(database, key: id) else {
        throw WorkspaceError.taskNotFound
      }
      // A disappearing editor must never replace a pending deletion with an update.
      guard task.deletedAt == nil else { return false }
      let previousTitle = task.title
      if let title {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { throw WorkspaceError.emptyTitle }
        task.title = cleanTitle
      }
      if let effort { task.effort = effort }
      if let description { task.taskDescription = description }
      if let descriptionAttributes {
        task.taskDescriptionAttributes = descriptionAttributes.jsonString
      }
      if let style {
        task.textColor = style.textColor
        task.highlightColor = style.highlightColor
        task.isUnderlined = style.isUnderlined
      }
      let renamed = task.title != previousTitle
      guard renamed || effort != nil || description != nil || descriptionAttributes != nil || style != nil
      else { return false }
      task.updatedAt = now()
      try task.update(database)
      if renamed {
        try Self.markPending(
          database,
          taskID: task.id,
          origin: .local,
          mutation: .update,
          timestamp: task.updatedAt
        )
      }
      return renamed
    }
  }

  func setMainTaskReminderExcluded(id: UUID, excluded: Bool) throws {
    try database.queue.write { database in
      guard var task = try MainTask.fetchOne(database, key: id) else {
        throw WorkspaceError.taskNotFound
      }
      task.remindersExcluded = excluded
      task.updatedAt = now()
      try task.update(database)
    }
  }

  func completeMainTask(id: UUID) throws {
    try database.queue.write { database in
      guard var task = try MainTask.fetchOne(database, key: id) else {
        throw WorkspaceError.taskNotFound
      }
      guard task.deletedAt == nil, task.completedAt == nil else { return }
      let timestamp = now()
      task.completedAt = timestamp
      task.updatedAt = timestamp
      try task.update(database)
      try Self.markPending(
        database,
        taskID: task.id,
        origin: .local,
        mutation: .update,
        timestamp: timestamp
      )
    }
  }

  func softDeleteMainTask(id: UUID) throws {
    defer { try? maintainAttachmentFiles() }
    try database.queue.write { database in
      guard var task = try MainTask.fetchOne(database, key: id) else {
        throw WorkspaceError.taskNotFound
      }
      let timestamp = now()
      task.deletedAt = timestamp
      task.updatedAt = timestamp
      try task.update(database)
      try Self.markPending(
        database,
        taskID: task.id,
        origin: .local,
        mutation: .delete,
        timestamp: timestamp
      )
      try Self.enforceDeletedMainTaskRetention(in: database)
    }
  }

  func reorderMainTasks(ids: [UUID]) throws {
    try database.queue.write { database in
      let current =
        try MainTask
        .filter(Column("deletedAt") == nil && Column("completedAt") == nil)
        .order(Column("sortIndex"), Column("id"))
        .fetchAll(database)
      try Self.validateOrder(current: current.map(\.id), requested: ids)
      try Self.applyOrder(
        ids,
        table: MainTask.databaseTableName,
        timestamp: now(),
        database: database
      )
    }
  }

  @discardableResult
  func createStep(
    mainTaskID: UUID,
    title: String,
    id: UUID = UUID()
  ) throws -> TaskStep {
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleanTitle.isEmpty else { throw WorkspaceError.emptyTitle }
    let timestamp = now()

    return try database.queue.write { database in
      guard let parent = try MainTask.fetchOne(database, key: mainTaskID),
        parent.deletedAt == nil, parent.completedAt == nil else {
        throw WorkspaceError.taskNotFound
      }
      let nextIndex = try Self.nextSortIndex(
        in: database,
        table: TaskStep.databaseTableName,
        predicate: "mainTaskID = ? AND deletedAt IS NULL",
        arguments: [mainTaskID]
      )
      var step = TaskStep(
        id: id,
        mainTaskID: mainTaskID,
        title: cleanTitle,
        sortIndex: nextIndex,
        isCompleted: false,
        notes: "",
        textColor: nil,
        highlightColor: nil,
        isUnderlined: false,
        createdAt: timestamp,
        updatedAt: timestamp,
        deletedAt: nil
      )
      try step.insert(database)
      return step
    }
  }

  func updateStep(
    id: UUID,
    title: String? = nil,
    titleAttributes: RichTextAttributes? = nil,
    notes: String? = nil,
    notesAttributes: RichTextAttributes? = nil,
    isCompleted: Bool? = nil,
    style: ItemStyle? = nil
  ) throws {
    try database.queue.write { database in
      guard var step = try TaskStep.fetchOne(database, key: id) else {
        throw WorkspaceError.stepNotFound
      }
      if let title {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { throw WorkspaceError.emptyTitle }
        step.title = cleanTitle
      }
      if let titleAttributes {
        step.titleAttributes = titleAttributes.jsonString
      }
      if let notes { step.notes = notes }
      if let notesAttributes {
        step.notesAttributes = notesAttributes.jsonString
      }
      if let isCompleted { step.isCompleted = isCompleted }
      if let style {
        step.textColor = style.textColor
        step.highlightColor = style.highlightColor
        step.isUnderlined = style.isUnderlined
      }
      step.updatedAt = now()
      try step.update(database)
    }
  }

  func softDeleteStep(id: UUID) throws {
    try database.queue.write { database in
      guard var step = try TaskStep.fetchOne(database, key: id) else {
        throw WorkspaceError.stepNotFound
      }
      step.deletedAt = now()
      step.updatedAt = now()
      try step.update(database)
    }
  }

  func reorderSteps(mainTaskID: UUID, ids: [UUID]) throws {
    try database.queue.write { database in
      let current =
        try TaskStep
        .filter(Column("mainTaskID") == mainTaskID && Column("deletedAt") == nil)
        .order(Column("sortIndex"), Column("id"))
        .fetchAll(database)
      try Self.validateOrder(current: current.map(\.id), requested: ids)
      try Self.applyOrder(
        ids,
        table: TaskStep.databaseTableName,
        timestamp: now(),
        database: database
      )
    }
  }

  func saveDraft(body: String, revision: UUID) throws {
    try saveDraft(body: body, attributes: .empty, revision: revision)
  }

  func saveDraft(
    body: String,
    attributes: RichTextAttributes,
    revision: UUID
  ) throws {
    try database.queue.write { database in
      if try WorkspaceNote
        .filter(Column("sourceDraftRevision") == revision)
        .fetchCount(database) > 0
      {
        return
      }

      var draft = QuickNoteDraft(
        revision: revision,
        body: body,
        bodyAttributes: attributes.jsonString,
        updatedAt: now()
      )
      try draft.save(database)
    }
  }

  @discardableResult
  func commitDraft(body: String, revision: UUID) throws -> WorkspaceNote? {
    try commitDraft(body: body, attributes: .empty, revision: revision)
  }

  @discardableResult
  func commitDraft(
    body: String,
    attributes: RichTextAttributes,
    revision: UUID
  ) throws -> WorkspaceNote? {
    return try database.queue.write { database in
      if let existing =
        try WorkspaceNote
        .filter(Column("sourceDraftRevision") == revision)
        .fetchOne(database)
      {
        try QuickNoteDraft.filter(Column("revision") == revision).deleteAll(database)
        return existing
      }

      let draft = try QuickNoteDraft.fetchOne(database, key: QuickNoteDraft.singletonID)
      let ownsDraft = draft?.revision == revision
      let imageCount = ownsDraft
        ? try NoteAttachment.filter(Column("draftID") == QuickNoteDraft.singletonID).fetchCount(database)
        : 0
      guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || imageCount > 0 else {
        try QuickNoteDraft.filter(Column("revision") == revision).deleteAll(database)
        return nil
      }
      let timestamp = now()
      let nextIndex = try Self.nextSortIndex(
        in: database,
        table: WorkspaceNote.databaseTableName,
        predicate: "mainTaskID IS NULL AND deletedAt IS NULL"
      )
      var note = WorkspaceNote(
        id: UUID(),
        title: nil,
        body: body,
        bodyAttributes: attributes.jsonString,
        mainTaskID: nil,
        sourceDraftRevision: revision,
        sortIndex: nextIndex,
        createdAt: timestamp,
        updatedAt: timestamp,
        deletedAt: nil
      )
      try note.insert(database)
      if ownsDraft {
        try database.execute(sql: "UPDATE noteAttachment SET noteID = ?, draftID = NULL WHERE draftID = ?", arguments: [note.id, QuickNoteDraft.singletonID])
        try QuickNoteDraft.filter(Column("revision") == revision).deleteAll(database)
      }
      return note
    }
  }

  func clearDraft(revision: UUID? = nil) throws {
    defer { try? maintainAttachmentFiles() }
    try database.queue.write { database in
      if let revision {
        try QuickNoteDraft.filter(Column("revision") == revision).deleteAll(database)
      } else {
        try QuickNoteDraft.deleteOne(database, key: QuickNoteDraft.singletonID)
      }
    }
  }

  /// Decoding/file writes run on this actor, never on the UI actor. No suspension
  /// occurs between finalizing files, committing ownership, and cleanup.
  func addImages(_ images: [Data], to owner: AttachmentOwner) throws {
    var created: [NoteAttachment] = []
    do {
      for data in images {
        created.append(try attachmentFiles.write(data, order: created.count, now: now()))
      }
      try database.queue.write { db in
        let noteID: UUID?
        let draftID: String?
        switch owner {
        case .note(let id):
          guard let note = try WorkspaceNote.fetchOne(db, key: id), note.deletedAt == nil else {
            throw WorkspaceError.noteNotFound
          }
          noteID = id
          draftID = nil
        case .draft(let revision, let body):
          if let committed = try WorkspaceNote.filter(Column("sourceDraftRevision") == revision).fetchOne(db) {
            noteID = committed.id
            draftID = nil
          } else {
            var draft = QuickNoteDraft(revision: revision, body: body, updatedAt: now())
            try draft.save(db)
            noteID = nil
            draftID = QuickNoteDraft.singletonID
          }
        }
        let count = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(sortIndex), -1) + 1 FROM noteAttachment WHERE noteID IS ? AND draftID IS ?", arguments: [noteID, draftID]) ?? 0
        for (index, var attachment) in created.enumerated() {
          attachment.noteID = noteID
          attachment.draftID = draftID
          attachment.sortIndex = count + index
          try attachment.insert(db)
        }
        if let noteID {
          try db.execute(sql: "UPDATE workspaceNote SET updatedAt = ? WHERE id = ?", arguments: [now(), noteID])
        }
      }
    } catch {
      for attachment in created { try? attachmentFiles.remove(attachment.filename) }
      throw error
    }
  }

  func removeAttachment(id: UUID) throws {
    try database.queue.write { db in _ = try NoteAttachment.deleteOne(db, key: id) }
    try? maintainAttachmentFiles()
  }

  func maintainAttachmentFiles() throws {
    let (referenced, pending) = try database.queue.read { db in
      (Set(try String.fetchAll(db, sql: "SELECT filename FROM noteAttachment")),
       try String.fetchAll(db, sql: "SELECT filename FROM attachmentFileDeletion"))
    }
    for filename in pending where !referenced.contains(filename) {
      do {
        try attachmentFiles.remove(filename)
        try database.queue.write { db in
          try db.execute(sql: "DELETE FROM attachmentFileDeletion WHERE filename = ?", arguments: [filename])
        }
      } catch { /* Durable queue retries on next maintenance pass. */ }
    }
    try attachmentFiles.removeUnreferenced(keeping: referenced.union(pending))
  }

  func updateNoteTitle(id: UUID, title: String?) throws {
    try database.queue.write { database in
      guard var note = try WorkspaceNote.fetchOne(database, key: id) else {
        throw WorkspaceError.noteNotFound
      }
      note.title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
      if note.title?.isEmpty == true { note.title = nil }
      note.updatedAt = now()
      try note.update(database)
    }
  }

  func updateNoteBody(id: UUID, body: String) throws {
    try updateNoteBody(id: id, body: body, attributes: .empty)
  }

  func updateNoteBody(
    id: UUID,
    body: String,
    attributes: RichTextAttributes
  ) throws {
    try database.queue.write { database in
      guard var note = try WorkspaceNote.fetchOne(database, key: id) else {
        throw WorkspaceError.noteNotFound
      }
      note.body = body
      note.bodyAttributes = attributes.jsonString
      note.updatedAt = now()
      try note.update(database)
    }
  }

  func softDeleteNote(id: UUID) throws {
    try database.queue.write { database in
      guard var note = try WorkspaceNote.fetchOne(database, key: id) else {
        throw WorkspaceError.noteNotFound
      }
      note.deletedAt = now()
      note.updatedAt = now()
      try note.update(database)
    }
  }

  func reorderQuickNotes(ids: [UUID]) throws {
    try database.queue.write { database in
      let current =
        try WorkspaceNote
        .filter(Column("mainTaskID") == nil && Column("deletedAt") == nil)
        .order(Column("sortIndex"), Column("id"))
        .fetchAll(database)
      try Self.validateOrder(current: current.map(\.id), requested: ids)
      try Self.applyOrder(
        ids,
        table: WorkspaceNote.databaseTableName,
        timestamp: now(),
        database: database
      )
    }
  }

  func moveQuickNote(id: UUID, to mainTaskID: UUID) throws {
    try database.queue.write { database in
      guard var note = try WorkspaceNote.fetchOne(database, key: id),
        note.mainTaskID == nil,
        note.deletedAt == nil
      else {
        throw WorkspaceError.noteNotFound
      }
      guard let task = try MainTask.fetchOne(database, key: mainTaskID),
        task.deletedAt == nil, task.completedAt == nil
      else {
        throw WorkspaceError.taskNotFound
      }

      note.mainTaskID = mainTaskID
      note.sortIndex = try Self.nextSortIndex(
        in: database,
        table: WorkspaceNote.databaseTableName,
        predicate: "mainTaskID = ? AND deletedAt IS NULL",
        arguments: [mainTaskID]
      )
      note.updatedAt = now()
      try note.update(database)
    }
  }

  func syncTaskStates() throws -> [SyncTaskState] {
    try database.queue.read { database in
      let tasks = try MainTask.order(Column("createdAt"), Column("id")).fetchAll(database)
      let records = try ReminderSyncRecord.fetchAll(database)
      let recordsByTask = Dictionary(uniqueKeysWithValues: records.map { ($0.taskID, $0) })
      return tasks.map { SyncTaskState(task: $0, sync: recordsByTask[$0.id]) }
    }
  }

  func reminderDeletionTombstones() throws -> [ReminderDeletionTombstone] {
    try database.queue.read { database in
      try ReminderDeletionTombstone
        .order(Column("deletedAt"), Column("taskID"))
        .fetchAll(database)
    }
  }

  func completeReminderDeletion(taskID: UUID) throws {
    try database.queue.write { database in
      _ = try ReminderDeletionTombstone.deleteOne(database, key: taskID)
    }
  }

  func markReminderDeletionFailure(taskID: UUID, code: String) throws {
    try database.queue.write { database in
      guard var tombstone = try ReminderDeletionTombstone.fetchOne(database, key: taskID)
      else { return }
      tombstone.retryCount += 1
      tombstone.lastErrorCode = code
      try tombstone.update(database)
    }
  }

  func storedReminderListIdentifier() throws -> String? {
    try database.queue.read { database in
      try String.fetchOne(
        database,
        sql: "SELECT value FROM appSetting WHERE key = ?",
        arguments: ["reminders.listIdentifier"]
      )
    }
  }

  func storeReminderListIdentifier(_ identifier: String) throws {
    try database.queue.write { database in
      try Self.writeSetting(
        key: "reminders.listIdentifier",
        value: identifier,
        timestamp: now(),
        database: database
      )
    }
  }

  func storeReminderSettings(_ settings: ReminderSettings) throws {
    try database.queue.write { database in
      let timestamp = now()
      try Self.writeSetting(
        key: "reminders.enabled",
        value: settings.isEnabled ? "true" : "false",
        timestamp: timestamp,
        database: database
      )
      try Self.writeSetting(
        key: "reminders.frequency",
        value: Self.frequencyKey(for: settings.frequency),
        timestamp: timestamp,
        database: database
      )
      try Self.writeSetting(
        key: "reminders.customIntervalSeconds",
        value: String(Int(settings.customInterval.rounded())),
        timestamp: timestamp,
        database: database
      )
      if let pausedUntil = settings.pausedUntil {
        try Self.writeSetting(
          key: "reminders.pausedUntil",
          value: Self.string(fromSettingDate: pausedUntil),
          timestamp: timestamp,
          database: database
        )
      } else {
        try database.execute(
          sql: "DELETE FROM appSetting WHERE key = ?",
          arguments: ["reminders.pausedUntil"]
        )
      }
    }
  }

  func firstReminderEligibleMainTask() throws -> MainTask? {
    try database.queue.read { database in
      let tasks =
        try MainTask
        .filter(Column("deletedAt") == nil && Column("completedAt") == nil)
        .order(Column("sortIndex"), Column("id"))
        .fetchAll(database)
      return ReminderEligibility.firstEligibleTask(in: tasks)
    }
  }

  @discardableResult
  func importReminder(
    title: String,
    isCompleted: Bool,
    calendarItemIdentifier: String,
    externalIdentifier: String?,
    externalModifiedAt: Date?
  ) throws -> MainTask {
    let timestamp = now()
    return try database.queue.write { database in
      if let mapping =
        try ReminderSyncRecord
        .filter(Column("calendarItemIdentifier") == calendarItemIdentifier)
        .fetchOne(database),
        let existing = try MainTask.fetchOne(database, key: mapping.taskID)
      {
        return existing
      }
      let nextIndex = try Self.nextSortIndex(
        in: database,
        table: MainTask.databaseTableName,
        predicate: "deletedAt IS NULL AND completedAt IS NULL"
      )
      var task = MainTask(
        id: UUID(),
        reminderIdentifier: calendarItemIdentifier,
        title: title,
        effort: nil,
        sortIndex: nextIndex,
        taskDescription: "",
        textColor: nil,
        highlightColor: nil,
        isUnderlined: false,
        createdAt: timestamp,
        updatedAt: timestamp,
        completedAt: isCompleted ? timestamp : nil,
        deletedAt: nil
      )
      try task.insert(database)
      var sync = ReminderSyncRecord(
        taskID: task.id,
        calendarItemIdentifier: calendarItemIdentifier,
        externalIdentifier: externalIdentifier,
        origin: .reminders,
        baselineTitle: title,
        baselineCompleted: isCompleted,
        baselineExternalModifiedAt: externalModifiedAt,
        localCoreUpdatedAt: timestamp,
        lastSuccessfulSyncAt: timestamp,
        pendingMutation: nil,
        retryCount: 0,
        lastErrorCode: nil
      )
      try sync.insert(database)
      return task
    }
  }

  func applyExternalCore(
    taskID: UUID,
    title: String,
    isCompleted: Bool,
    calendarItemIdentifier: String,
    externalIdentifier: String?,
    externalModifiedAt: Date?,
    expected: MainTask? = nil
  ) throws {
    try database.queue.write { database in
      guard var task = try MainTask.fetchOne(database, key: taskID) else {
        throw WorkspaceError.taskNotFound
      }
      let timestamp = now()
      let changed = expected.map {
        task.title != $0.title || task.completedAt != $0.completedAt || task.deletedAt != $0.deletedAt
      } ?? false
      // Merge independent changes even if the other field changed during the fetch.
      if task.deletedAt == nil {
        if expected == nil || task.title == expected?.title { task.title = title }
        if isCompleted { task.completedAt = task.completedAt ?? timestamp }
      }
      task.reminderIdentifier = calendarItemIdentifier
      task.updatedAt = timestamp
      try task.update(database)
      var sync =
        try ReminderSyncRecord.fetchOne(database, key: taskID)
        ?? ReminderSyncRecord(
          taskID: taskID,
          calendarItemIdentifier: nil,
          externalIdentifier: nil,
          origin: .reminders,
          baselineTitle: nil,
          baselineCompleted: nil,
          baselineExternalModifiedAt: nil,
          localCoreUpdatedAt: timestamp,
          lastSuccessfulSyncAt: nil,
          pendingMutation: nil,
          retryCount: 0,
          lastErrorCode: nil
        )
      sync.calendarItemIdentifier = calendarItemIdentifier
      sync.externalIdentifier = externalIdentifier
      sync.baselineTitle = title
      sync.baselineCompleted = isCompleted
      sync.baselineExternalModifiedAt = externalModifiedAt
      sync.lastSuccessfulSyncAt = timestamp
      if !changed { sync.pendingMutation = nil }
      sync.retryCount = 0
      sync.lastErrorCode = nil
      try sync.save(database)
    }
  }

  func markSyncSuccess(
    taskID: UUID,
    calendarItemIdentifier: String,
    externalIdentifier: String?,
    title: String,
    isCompleted: Bool,
    externalModifiedAt: Date?,
    expected: MainTask? = nil
  ) throws {
    try database.queue.write { database in
      guard var task = try MainTask.fetchOne(database, key: taskID) else {
        throw WorkspaceError.taskNotFound
      }
      let changed = expected.map {
        task.title != $0.title || task.completedAt != $0.completedAt || task.deletedAt != $0.deletedAt
      } ?? false
      task.reminderIdentifier = calendarItemIdentifier
      try task.update(database)
      var sync =
        try ReminderSyncRecord.fetchOne(database, key: taskID)
        ?? ReminderSyncRecord(
          taskID: taskID,
          calendarItemIdentifier: nil,
          externalIdentifier: nil,
          origin: .local,
          baselineTitle: nil,
          baselineCompleted: nil,
          baselineExternalModifiedAt: nil,
          localCoreUpdatedAt: now(),
          lastSuccessfulSyncAt: nil,
          pendingMutation: nil,
          retryCount: 0,
          lastErrorCode: nil
        )
      sync.calendarItemIdentifier = calendarItemIdentifier
      sync.externalIdentifier = externalIdentifier
      sync.baselineTitle = title
      sync.baselineCompleted = isCompleted
      sync.baselineExternalModifiedAt = externalModifiedAt
      sync.lastSuccessfulSyncAt = now()
      if !changed { sync.pendingMutation = nil }
      sync.retryCount = 0
      sync.lastErrorCode = nil
      try sync.save(database)
    }
  }

  // Legacy "missing" rows could have come from failed EventKit reads.
  static let confirmedAbsence = "missing.valid"

  func invalidateMissingEvidence() throws {
    try database.queue.write { db in
      try db.execute(sql: """
        UPDATE reminderSync SET lastErrorCode = NULL
        WHERE lastErrorCode = ?
        """, arguments: [Self.confirmedAbsence])
    }
  }

  func markSyncFailure(taskID: UUID, code: String) throws {
    try database.queue.write { database in
      guard var sync = try ReminderSyncRecord.fetchOne(database, key: taskID) else {
        return
      }
      sync.retryCount += 1
      sync.lastErrorCode = code
      try sync.update(database)
    }
  }

  @discardableResult
  func confirmExternalDeletion(taskID: UUID, expectedMapping: String? = nil) throws -> Bool {
    defer { try? maintainAttachmentFiles() }
    return try database.queue.write { database in
      guard var task = try MainTask.fetchOne(database, key: taskID) else { return true }
      let sync = try ReminderSyncRecord.fetchOne(database, key: taskID)
      if let expectedMapping {
        guard sync?.calendarItemIdentifier == expectedMapping,
          sync?.lastErrorCode == Self.confirmedAbsence else { return false }
      }
      let timestamp = now()
      task.deletedAt = task.deletedAt ?? timestamp
      task.updatedAt = timestamp
      try task.update(database)
      if var sync {
        sync.lastErrorCode = nil
        sync.retryCount = 0
        sync.pendingMutation = nil
        sync.lastSuccessfulSyncAt = timestamp
        try sync.update(database)
      }
      try Self.enforceDeletedMainTaskRetention(in: database)
      return true
    }
  }

  private static func fetchSnapshot(_ database: Database, visibleOnly: Bool) throws -> WorkspaceSnapshot {
    let activeTasks =
      try MainTask
      .filter(Column("deletedAt") == nil && Column("completedAt") == nil)
      .order(Column("sortIndex"), Column("id"))
      .fetchAll(database)
    let recentlyCompleted =
      try MainTask
      .filter(Column("deletedAt") == nil && Column("completedAt") != nil)
      .order(Column("completedAt").desc, Column("id"))
      .limit(5)
      .fetchAll(database)
    // Keep history in storage, but avoid decoding its children on every UI refresh.
    let activeIDs = "SELECT id FROM mainTask WHERE deletedAt IS NULL AND completedAt IS NULL"
    let visibleNotes = "deletedAt IS NULL AND (mainTaskID IS NULL OR mainTaskID IN (\(activeIDs)))"
    let steps = try TaskStep
      .filter(sql: visibleOnly ? "deletedAt IS NULL AND mainTaskID IN (\(activeIDs))" : "deletedAt IS NULL")
      .order(Column("mainTaskID"), Column("sortIndex"), Column("id"))
      .fetchAll(database)
    let notes = try WorkspaceNote
      .filter(sql: visibleOnly ? visibleNotes : "deletedAt IS NULL")
      .order(Column("mainTaskID"), Column("sortIndex"), Column("id"))
      .fetchAll(database)
    let images = try NoteAttachment
      .filter(sql: visibleOnly
        ? "noteID IN (SELECT id FROM workspaceNote WHERE \(visibleNotes))"
        : "noteID IS NOT NULL")
      .order(Column("sortIndex"), Column("id")).fetchAll(database)
    let draft = try QuickNoteDraft.fetchOne(
      database,
      key: QuickNoteDraft.singletonID
    )

    return WorkspaceSnapshot(
      quickNotes: notes.filter { $0.mainTaskID == nil },
      activeTasks: activeTasks,
      recentlyCompleted: recentlyCompleted,
      stepsByTask: Dictionary(grouping: steps, by: \.mainTaskID),
      attachedNotesByTask: Dictionary(
        grouping: notes.filter { $0.mainTaskID != nil },
        by: { $0.mainTaskID! }
      ),
      draft: draft,
      attachmentsByNote: Dictionary(grouping: images, by: { $0.noteID! }),
      draftAttachments: try NoteAttachment.filter(Column("draftID") != nil)
        .order(Column("sortIndex"), Column("id")).fetchAll(database),
      reminderSettings: try fetchReminderSettings(database)
    )
  }

  private static func fetchReminderSettings(_ database: Database) throws -> ReminderSettings {
    let rows = try Row.fetchAll(
      database,
      sql: "SELECT key, value FROM appSetting WHERE key LIKE 'reminders.%'"
    )
    let values = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (String, String)? in
      guard let key: String = row["key"], let value: String = row["value"] else { return nil }
      return (key, value)
    })
    let storedCustomInterval = TimeInterval(
      Int(values["reminders.customIntervalSeconds"] ?? "")
        ?? Int(ReminderSettings.defaultCustomInterval)
    )
    let customInterval = ReminderMinuteRange.interval(
      for: Int(storedCustomInterval / 60)
    )
    let frequency = frequency(
      for: values["reminders.frequency"],
      customInterval: customInterval
    )
    let pausedUntil = values["reminders.pausedUntil"].flatMap {
      date(fromSettingString: $0)
    }
    return ReminderSettings(
      isEnabled: values["reminders.enabled"] != "false",
      frequency: frequency,
      customInterval: customInterval,
      pausedUntil: pausedUntil
    )
  }

  private static func frequency(
    for key: String?,
    customInterval: TimeInterval
  ) -> ReminderFrequency {
    switch key {
    case "minutes15": .minutes15
    case "minutes30": .minutes30
    case "hours2": .hours2
    case "hours3": .hours3
    case "custom": .custom(customInterval)
    default: .hour1
    }
  }

  private static func frequencyKey(for frequency: ReminderFrequency) -> String {
    switch frequency {
    case .minutes15: "minutes15"
    case .minutes30: "minutes30"
    case .hour1: "hour1"
    case .hours2: "hours2"
    case .hours3: "hours3"
    case .custom: "custom"
    }
  }

  private static func date(fromSettingString value: String) -> Date? {
    settingDateFormatter().date(from: value)
  }

  private static func string(fromSettingDate date: Date) -> String {
    settingDateFormatter().string(from: date)
  }

  private static func settingDateFormatter() -> ISO8601DateFormatter {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }

  private static func writeSetting(
    key: String,
    value: String,
    timestamp: Date,
    database: Database
  ) throws {
    try database.execute(
      sql: """
        INSERT INTO appSetting (key, value, updatedAt) VALUES (?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value, updatedAt = excluded.updatedAt
        """,
      arguments: [key, value, timestamp]
    )
  }

  private static func nextSortIndex(
    in database: Database,
    table: String,
    predicate: String,
    arguments: StatementArguments = []
  ) throws -> Int {
    let maximum = try Int.fetchOne(
      database,
      sql: "SELECT MAX(sortIndex) FROM \(table) WHERE \(predicate)",
      arguments: arguments
    )
    return (maximum ?? -1) + 1
  }

  private static func validateOrder(current: [UUID], requested: [UUID]) throws {
    guard current.count == requested.count,
      Set(current) == Set(requested),
      Set(requested).count == requested.count
    else {
      throw WorkspaceError.invalidOrder
    }
  }

  private static func applyOrder(
    _ ids: [UUID],
    table: String,
    timestamp: Date,
    database: Database
  ) throws {
    for (index, id) in ids.enumerated() {
      try database.execute(
        sql: "UPDATE \(table) SET sortIndex = ?, updatedAt = ? WHERE id = ?",
        arguments: [index, timestamp, id]
      )
    }
  }

  private static func markPending(
    _ database: Database,
    taskID: UUID,
    origin: TaskOrigin,
    mutation: SyncPendingMutation,
    timestamp: Date
  ) throws {
    var sync =
      try ReminderSyncRecord.fetchOne(database, key: taskID)
      ?? ReminderSyncRecord(
        taskID: taskID,
        calendarItemIdentifier: nil,
        externalIdentifier: nil,
        origin: origin,
        baselineTitle: nil,
        baselineCompleted: nil,
        baselineExternalModifiedAt: nil,
        localCoreUpdatedAt: timestamp,
        lastSuccessfulSyncAt: nil,
        pendingMutation: nil,
        retryCount: 0,
        lastErrorCode: nil
      )
    sync.localCoreUpdatedAt = timestamp
    sync.pendingMutation = mutation
    sync.lastErrorCode = nil
    try sync.save(database)
  }

  private static func enforceDeletedMainTaskRetention(in database: Database) throws {
    let deletedCount =
      try MainTask
      .filter(Column("deletedAt") != nil)
      .fetchCount(database)
    let purgeCount = deletedCount - deletedMainTaskRetentionLimit
    guard purgeCount > 0 else { return }

    let tasksToPurge =
      try MainTask
      .filter(Column("deletedAt") != nil)
      .order(Column("deletedAt"), Column("id"))
      .limit(purgeCount)
      .fetchAll(database)

    for task in tasksToPurge {
      let sync = try ReminderSyncRecord.fetchOne(database, key: task.id)
      if sync?.pendingMutation == .delete,
        let calendarItemIdentifier = sync?.calendarItemIdentifier ?? task.reminderIdentifier,
        let deletedAt = task.deletedAt
      {
        var tombstone = ReminderDeletionTombstone(
          taskID: task.id,
          calendarItemIdentifier: calendarItemIdentifier,
          deletedAt: deletedAt,
          retryCount: sync?.retryCount ?? 0,
          lastErrorCode: sync?.lastErrorCode
        )
        try tombstone.save(database)
      }
      _ = try MainTask.deleteOne(database, key: task.id)
    }
  }
}

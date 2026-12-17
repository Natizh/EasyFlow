import Foundation
import SwiftUI

enum RemindersSyncStatus: Equatable, Sendable {
  case needsAccess
  case requesting
  case synchronizing
  case connected
  case denied
  case ambiguousList
  case error(String)
}

@MainActor
final class RemindersSyncCoordinator: ObservableObject {
  @Published private(set) var status: RemindersSyncStatus = .needsAccess

  private let repository: WorkspaceRepository
  private let adapter: RemindersAdapter
  private var syncTask: Task<Void, Never>?
  private var needsAnotherPass = false
  private var changesTask: Task<Void, Never>?

  init(repository: WorkspaceRepository, adapter: RemindersAdapter) {
    self.repository = repository
    self.adapter = adapter
  }

  func start() {
    switch adapter.authorizationState {
    case .notDetermined:
      requestAccess()
    case .fullAccess:
      synchronize()
    case .denied, .restricted:
      status = .denied
    case .unavailable:
      status = .error("Reminders unavailable")
    case .requesting:
      status = .requesting
    case .error(let message):
      status = .error(message)
    }
    changesTask = Task { [weak self, adapter] in
      for await _ in adapter.changes() {
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        self?.synchronize()
      }
    }
  }

  func stop() {
    syncTask?.cancel()
    changesTask?.cancel()
  }

  func requestAccess() {
    guard status != .requesting else { return }
    status = .requesting
    Task { [weak self, adapter] in
      do {
        if try await adapter.requestFullAccess() {
          self?.synchronize()
        } else {
          self?.status = .denied
        }
      } catch {
        self?.status = .error("Authorization failed")
      }
    }
  }

  func retry() {
    if adapter.authorizationState == .fullAccess { synchronize() } else { requestAccess() }
  }

  func localCoreChanged() {
    guard adapter.authorizationState == .fullAccess else { return }
    synchronize()
  }

  func synchronize() {
    guard syncTask == nil else {
      needsAnotherPass = true
      return
    }
    status = .synchronizing
    syncTask = Task { [weak self] in
      guard let self else { return }
      defer { self.syncTask = nil }
      await self.performSynchronization()
      while self.needsAnotherPass && !Task.isCancelled {
        self.needsAnotherPass = false
        self.status = .synchronizing
        await self.performSynchronization()
      }
    }
  }

  private func performSynchronization() async {
    guard adapter.authorizationState == .fullAccess else {
      try? await repository.invalidateMissingEvidence()
      status = .denied
      return
    }
    do {
      let persisted = try await repository.storedReminderListIdentifier()
      let lists = try adapter.lists()
      // Never compare mappings from one list against a replacement list.
      if let persisted, !lists.contains(where: { $0.id == persisted && $0.isWritable }) {
        try await repository.invalidateMissingEvidence()
        status = .error("Original list unavailable")
        return
      }
      let list: ReminderListSnapshot
      switch ReminderListSelector.select(persistedIdentifier: persisted, lists: lists) {
      case .use(let existing):
        list = existing
      case .create:
        list = try adapter.createList(named: "EasyFlow")
      case .ambiguous:
        status = .ambiguousList
        return
      }
      if persisted == nil {
        try await repository.invalidateMissingEvidence()
        try await repository.storeReminderListIdentifier(list.id)
      }
      let externalItems = try await adapter.reminders(inList: list.id)
      try Task.checkCancellation()
      // Access or the selected calendar can disappear while EventKit is fetching.
      guard adapter.authorizationState == .fullAccess,
        try adapter.lists().contains(where: { $0.id == list.id && $0.isWritable })
      else {
        try await repository.invalidateMissingEvidence()
        status = adapter.authorizationState == .fullAccess ? .error("Original list unavailable") : .denied
        return
      }
      let complete = try await reconcile(list: list, externalItems: externalItems)
      status = complete ? .connected : .error("Changes pending")
    } catch {
      try? await repository.invalidateMissingEvidence()
      status = .error("Synchronization failed")
    }
  }

  private func reconcile(
    list: ReminderListSnapshot,
    externalItems: [ReminderItemSnapshot]
  ) async throws -> Bool {
    var complete = true
    let deletionTombstones = try await repository.reminderDeletionTombstones()
    let states = try await repository.syncTaskStates()
    var externalByID: [String: ReminderItemSnapshot] = [:]
    for item in externalItems {
      let id = item.calendarItemIdentifier
      guard !id.isEmpty, externalByID[id] == nil else { throw CocoaError(.fileReadCorruptFile) }
      externalByID[id] = item
    }

    for tombstone in deletionTombstones {
      try Task.checkCancellation()
      guard externalByID.removeValue(forKey: tombstone.calendarItemIdentifier) != nil else {
        try await repository.completeReminderDeletion(taskID: tombstone.taskID)
        continue
      }
      do {
        try adapter.deleteReminder(identifier: tombstone.calendarItemIdentifier)
        try await repository.completeReminderDeletion(taskID: tombstone.taskID)
      } catch {
        complete = false
        try await repository.markReminderDeletionFailure(
          taskID: tombstone.taskID,
          code: "delete"
        )
      }
    }

    for state in states {
      try Task.checkCancellation()
      let task = state.task
      let sync = state.sync
      if sync?.pendingMutation == .delete || task.deletedAt != nil {
        if let identifier = sync?.calendarItemIdentifier,
          externalByID.removeValue(forKey: identifier) != nil
        {
          do {
            try adapter.deleteReminder(identifier: identifier)
            try await repository.confirmExternalDeletion(taskID: task.id)
          } catch {
            complete = false
            try await repository.markSyncFailure(taskID: task.id, code: "delete")
          }
        } else if sync?.pendingMutation == .delete {
          try await repository.confirmExternalDeletion(taskID: task.id)
        }
        continue
      }

      guard let sync, let identifier = sync.calendarItemIdentifier else {
        do {
          let created = try adapter.createReminder(
            inList: list.id,
            title: task.title,
            isCompleted: task.completedAt != nil
          )
          try await repository.markSyncSuccess(
            taskID: task.id,
            calendarItemIdentifier: created.calendarItemIdentifier,
            externalIdentifier: created.externalIdentifier,
            title: created.title,
            isCompleted: created.isCompleted,
            externalModifiedAt: created.lastModifiedAt,
            expected: task
          )
        } catch {
          complete = false
          try await repository.markSyncFailure(taskID: task.id, code: "create")
        }
        continue
      }

      guard let external = externalByID.removeValue(forKey: identifier) else {
        if sync.lastErrorCode == WorkspaceRepository.confirmedAbsence {
          let deleted = try await repository.confirmExternalDeletion(
            taskID: task.id, expectedMapping: identifier
          )
          if !deleted { complete = false }
        } else {
          complete = false
          try await repository.markSyncFailure(taskID: task.id, code: WorkspaceRepository.confirmedAbsence)
        }
        continue
      }
      do {
        let resolved = try await reconcileMapped(task: task, sync: sync, external: external)
        if !resolved { complete = false }
      } catch {
        complete = false
        try await repository.markSyncFailure(taskID: task.id, code: "update")
      }
    }

    for external in externalByID.values.sorted(by: {
      $0.calendarItemIdentifier < $1.calendarItemIdentifier
    }) {
      _ = try await repository.importReminder(
        title: external.title,
        isCompleted: external.isCompleted,
        calendarItemIdentifier: external.calendarItemIdentifier,
        externalIdentifier: external.externalIdentifier,
        externalModifiedAt: external.lastModifiedAt
      )
    }
    return complete
  }

  private func reconcileMapped(
    task: MainTask,
    sync: ReminderSyncRecord,
    external: ReminderItemSnapshot
  ) async throws -> Bool {
    guard let baselineTitle = sync.baselineTitle,
      let baselineCompleted = sync.baselineCompleted
    else {
      let external =
        if task.completedAt != nil && !external.isCompleted {
          try adapter.updateReminder(
            identifier: external.calendarItemIdentifier,
            title: external.title,
            isCompleted: true
          )
        } else {
          external
        }
      try await repository.markSyncSuccess(
        taskID: task.id,
        calendarItemIdentifier: external.calendarItemIdentifier,
        externalIdentifier: external.externalIdentifier,
        title: external.title,
        isCompleted: external.isCompleted,
        externalModifiedAt: external.lastModifiedAt,
        expected: task
      )
      return true
    }
    let decision = ReminderReconciler.decide(
      local: ReminderCore(title: task.title, isCompleted: task.completedAt != nil),
      baseline: ReminderCore(title: baselineTitle, isCompleted: baselineCompleted),
      external: ReminderCore(title: external.title, isCompleted: external.isCompleted),
      localChangedAt: sync.localCoreUpdatedAt,
      externalChangedAt: external.lastModifiedAt
    )
    switch decision {
    case .conflict:
      try await repository.markSyncFailure(taskID: task.id, code: "conflict")
      return false
    case .noChange(let core):
      if sync.pendingMutation == nil && sync.lastErrorCode == nil && sync.retryCount == 0
        && sync.baselineTitle == core.title && sync.baselineCompleted == core.isCompleted
        && sync.baselineExternalModifiedAt == external.lastModifiedAt { return true }
      try await repository.markSyncSuccess(
        taskID: task.id,
        calendarItemIdentifier: external.calendarItemIdentifier,
        externalIdentifier: external.externalIdentifier,
        title: core.title,
        isCompleted: core.isCompleted,
        externalModifiedAt: external.lastModifiedAt,
        expected: task
      )
    case .apply(let core, let pushExternal, _):
      let finalExternal =
        pushExternal
        ? try adapter.updateReminder(
          identifier: external.calendarItemIdentifier,
          title: core.title,
          isCompleted: core.isCompleted
        ) : external
      try await repository.applyExternalCore(
        taskID: task.id,
        title: core.title,
        isCompleted: core.isCompleted,
        calendarItemIdentifier: finalExternal.calendarItemIdentifier,
        externalIdentifier: finalExternal.externalIdentifier,
        externalModifiedAt: finalExternal.lastModifiedAt,
        expected: task
      )
    }
    return true
  }
}

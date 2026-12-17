#!/bin/bash
# Unverified. Run only on an isolated Mac with a disposable user.
set -eu
[ "$(uname -s)" = Darwin ] || exit 2
cd "$(dirname "$0")/../../../.."
p=$(mktemp -d)
git archive bcf96d2 Package.swift Package.resolved Sources Tests | tar -xf - -C "$p"
cd "$p"
cat > Tests/EasyFlowTests/AuditProbe.swift <<'SWIFT'
import Foundation
import Testing
@testable import EasyFlow
@Test @MainActor func auditFirstMissingAfterError() async throws {
  let repo = WorkspaceRepository(database: try AppDatabase(inMemoryNamed: UUID().uuidString))
  let task = try await repo.createMainTask(title:"Fixture", effort:.one)
  let adapter = FakeRemindersAdapter()
  adapter.availableLists = [ReminderListSnapshot(id:"real-list", title:"EasyFlow", isWritable:true)]
  adapter.itemsByList["real-list"] = []
  let sync = RemindersSyncCoordinator(repository:repo,adapter:adapter)
  for round in 0...1 {
    if round == 1 {
      try await repo.markSyncFailure(taskID:task.id,code:"update")
      adapter.itemsByList["real-list"] = []
    }
    sync.synchronize()
    for _ in 0..<200 where sync.status == .synchronizing {
      try await Task.sleep(for:.milliseconds(10))
    }
    try #require(sync.status != .synchronizing)
    if round == 0 { try #require(adapter.createReminderCount == 1) }
    let snapshot = try await repo.snapshot()
    #expect(snapshot.activeTasks.map(\.id) == [task.id])
  }
}
SWIFT
swift test --force-resolved-versions --filter auditFirstMissingAfterError

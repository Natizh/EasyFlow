import Combine
import SwiftUI

@MainActor
final class AppShellViewModel: ObservableObject {
  let updates: SoftwareUpdateService
  @Published private(set) var snapshot = WorkspaceSnapshot.empty
  @Published private(set) var focusRequestID = 0
  @Published private(set) var newTaskTitleFocusRequestID = 0
  @Published var secondaryContext: SecondaryPanelContext?
  @Published var quickNoteDraft = ""
  @Published var quickNoteDraftAttributes = RichTextAttributes.empty
  @Published private(set) var isCommittingCapture = false
  @Published private(set) var pendingCaptureImageCount = 0
  @Published var panelSide: PanelSide {
    didSet {
      userDefaults.set(panelSide.rawValue, forKey: Self.panelSideKey)
      if oldValue != panelSide { onPanelSideChanged?(panelSide) }
    }
  }
  var onPanelSideChanged: ((PanelSide) -> Void)?
  @Published private(set) var panelCustomization: PanelCustomization {
    didSet {
      guard oldValue != panelCustomization else { return }
      userDefaults.set(panelCustomization.preset.rawValue, forKey: Self.panelSizePresetKey)
      userDefaults.set(Double(panelCustomization.customWidth), forKey: Self.panelCustomWidthKey)
      userDefaults.set(Double(panelCustomization.customHeight), forKey: Self.panelCustomHeightKey)
      onPanelCustomizationChanged?(panelCustomization)
    }
  }
  var onPanelCustomizationChanged: ((PanelCustomization) -> Void)?
  var onImagePreview: ((NoteAttachment) -> Void)?
  nonisolated let attachmentDirectory: URL
  private var captureTask: Task<Void, Never>?
  private var captureHasImages = false
  private var captureCommitFailed = false
  private var pendingImages: [(id: UUID, data: [Data])] = []
  private typealias WorkspaceWrite = @MainActor () async throws -> Void
  private struct FailedWrite {
    let id = UUID()
    let key: String
    let label: String
    let operation: WorkspaceWrite
  }
  private var writeTail: Task<Void, Never>?
  private var writeGeneration = 0
  @Published private var failedWrites: [FailedWrite] = []
  var unsavedChange: String? { failedWrites.first?.label }
  var unsavedChangeID: UUID? { failedWrites.first?.id }
  private var taskSession = UUID()
  @Published private(set) var isCreatingTask = false
  @Published var newTaskTitle = ""
  @Published var newTaskEffort: Effort?
  @Published var isSettingsPresented = false {
    didSet {
      if oldValue != isSettingsPresented {
        InputDiagnostics.record("settings presented=\(isSettingsPresented)")
        onSettingsPresentationChanged?(isSettingsPresented)
      }
    }
  }
  @Published var errorMessage: String?
  @Published private(set) var remindersStatus: RemindersSyncStatus
  @Published private(set) var routedTaskDragID: UUID?
  @Published private(set) var routedTaskInsertionIndex: Int?
  @Published private(set) var routedNoteDragID: UUID?
  @Published private(set) var routedNoteInsertionIndex: Int?
  @Published private(set) var routedNoteAttachmentTargetID: UUID?
  @Published private(set) var routedStepDragID: UUID?
  @Published private(set) var routedStepInsertionIndex: Int?
  @Published var appearanceMode: AppearanceMode {
    didSet {
      userDefaults.set(appearanceMode.rawValue, forKey: Self.appearanceModeKey)
    }
  }
  @Published private(set) var translucentBackgroundOverride: Bool?
  var usesTranslucentBackground: Bool {
    translucentBackgroundOverride ?? (appearanceMode != .standard)
  }
  @Published var mainTaskDensity: MainTaskDensity {
    didSet {
      userDefaults.set(mainTaskDensity.rawValue, forKey: Self.mainTaskDensityKey)
    }
  }
  @Published private(set) var launchAtLoginStatus: LaunchAtLoginStatus
  @Published private(set) var reminderSettings = ReminderSettings.defaults

  var onInteraction: (() -> Void)?
  var onSecondaryRequested: ((SecondaryPanelContext) -> Void)?
  var onSecondaryCleared: (() -> Void)?
  var onSettingsPresentationChanged: ((Bool) -> Void)?
  var onWorkspaceSnapshotChanged: ((WorkspaceSnapshot) -> Void)?
  var onTaskRowsChanged: (([MainTaskRowGeometry]) -> Void)?
  var onQuickNotesFrameChanged: ((CGRect?) -> Void)?
  var onSecondaryCollapseStripFrameChanged: ((CGRect?) -> Void)?
  var onQuickNoteRowsChanged: (([MainTaskRowGeometry]) -> Void)?
  var onStepRowsChanged: (([MainTaskRowGeometry]) -> Void)?
  var onStepExclusionsChanged: (([UUID: [CGRect]]) -> Void)?

  private let repository: WorkspaceRepository
  private let remindersSync: RemindersSyncCoordinator
  private let launchAtLoginService: LaunchAtLoginService
  private let userDefaults: UserDefaults
  private var remindersStatusCancellable: AnyCancellable?
  private var observationTask: Task<Void, Never>?
  private var draftSaveTask: Task<Void, Never>?
  private var draftRevision = UUID()
  private var loadedInitialDraft = false
  @Published private(set) var isSubmittingNewTask = false

  static let appearanceModeKey = "appearanceMode"
  static let panelSideKey = "panelSide"
  static let panelSizePresetKey = "panelSizePreset"
  static let panelCustomWidthKey = "panelCustomWidth"
  static let panelCustomHeightKey = "panelCustomHeight"
  static let translucentBackgroundKey = "translucentBackground"
  static let mainTaskDensityKey = "mainTaskDensity"

  init(
    repository: WorkspaceRepository,
    remindersSync: RemindersSyncCoordinator? = nil,
    updates: SoftwareUpdateService? = nil,
    userDefaults: UserDefaults = .standard
  ) {
    self.updates = updates ?? SoftwareUpdateService(defaults: userDefaults)
    self.repository = repository
    attachmentDirectory = repository.attachmentDirectory
    panelSide = PanelSide(rawValue: userDefaults.string(forKey: Self.panelSideKey) ?? "right") ?? .right
    panelCustomization = PanelCustomization(
      preset: PanelSizePreset(rawValue: userDefaults.string(forKey: Self.panelSizePresetKey) ?? "classic") ?? .classic,
      customWidth: PanelCustomization.clampedWidth(CGFloat(userDefaults.object(forKey: Self.panelCustomWidthKey) as? Double ?? 480)),
      customHeight: PanelCustomization.clampedHeight(CGFloat(userDefaults.object(forKey: Self.panelCustomHeightKey) as? Double ?? 720))
    )
    self.userDefaults = userDefaults
    let sync =
      remindersSync
      ?? RemindersSyncCoordinator(
        repository: repository,
        adapter: DisabledRemindersAdapter()
      )
    self.remindersSync = sync
    launchAtLoginService = LaunchAtLoginService()
    launchAtLoginStatus = launchAtLoginService.status
    appearanceMode =
      AppearanceMode(
        rawValue: userDefaults.string(forKey: Self.appearanceModeKey) ?? "standard"
      ) ?? .standard
    translucentBackgroundOverride = userDefaults.object(forKey: Self.translucentBackgroundKey) as? Bool
    mainTaskDensity =
      MainTaskDensity(
        rawValue: userDefaults.string(forKey: Self.mainTaskDensityKey) ?? "compact"
      ) ?? .compact
    remindersStatus = sync.status
    remindersStatusCancellable = sync.$status.sink { [weak self] in
      self?.remindersStatus = $0
    }
  }

  func start() {
    guard observationTask == nil else { return }
    updates.start()
    observationTask = Task { [weak self, repository] in
      do {
        try await repository.maintainAttachmentFiles()
        let stream = await repository.observe()
        for try await snapshot in stream {
          guard let self else { return }
          self.apply(snapshot)
        }
      } catch {
        self?.errorMessage = error.localizedDescription
      }
    }
    remindersSync.start()
  }

  func stop() {
    updates.stop()
    commitQuickNoteOnFocusLoss()
    observationTask?.cancel()
    observationTask = nil
    draftSaveTask?.cancel()
    draftSaveTask = nil
    remindersSync.stop()
  }

  func requestRemindersAccess() {
    remindersSync.requestAccess()
  }

  func retryRemindersSync() {
    remindersSync.retry()
  }

  func openRemindersPrivacySettings() {
    EventKitRemindersAdapter.openPrivacySettings()
  }

  func refreshLaunchAtLoginStatus() {
    launchAtLoginStatus = launchAtLoginService.status
  }

  func setLaunchAtLogin(_ isEnabled: Bool) {
    do {
      try launchAtLoginService.setEnabled(isEnabled)
      refreshLaunchAtLoginStatus()
    } catch {
      errorMessage = "EasyFlow couldn't update Launch at Login."
      refreshLaunchAtLoginStatus()
    }
  }

  func selectPanelSize(_ preset: PanelSizePreset) {
    var next = panelCustomization
    next.select(preset)
    panelCustomization = next
  }

  func setPanelWidth(_ width: CGFloat, preserving height: CGFloat) {
    var next = panelCustomization
    next.setWidth(width, preserving: height)
    panelCustomization = next
  }

  func setPanelHeight(_ height: CGFloat, preserving width: CGFloat) {
    var next = panelCustomization
    next.setHeight(height, preserving: width)
    panelCustomization = next
  }

  func setTranslucentBackground(_ enabled: Bool) {
    translucentBackgroundOverride = enabled
    userDefaults.set(enabled, forKey: Self.translucentBackgroundKey)
  }

  /// Manual app removal leaves the workspace and Reminders untouched.
  func prepareForManualRemoval() -> Bool {
    guard launchAtLoginService.status == .enabled || launchAtLoginService.status == .requiresApproval else {
      return true
    }
    do {
      try launchAtLoginService.setEnabled(false)
      refreshLaunchAtLoginStatus()
      return true
    } catch {
      errorMessage = "EasyFlow couldn't turn off Launch at Login. Please disable it in System Settings and try again."
      refreshLaunchAtLoginStatus()
      return false
    }
  }

  func requestQuickNoteFocus() {
    focusRequestID &+= 1
  }

  func toggleNewTaskCreation() {
    InputDiagnostics.record("newTask action=toggle creatingBefore=\(isCreatingTask)")
    if isCreatingTask {
      cancelNewTaskCreation()
    } else {
      beginNewTaskCreation()
    }
  }

  func beginNewTaskCreation() {
    taskSession = UUID()
    isSubmittingNewTask = false
    isCreatingTask = true
    newTaskEffort = .one
    newTaskTitleFocusRequestID &+= 1
    InputDiagnostics.record("newTask creating=true focusRequest=\(newTaskTitleFocusRequestID)")
    registerInteraction()
  }

  func cancelNewTaskCreation() {
    taskSession = UUID()
    isCreatingTask = false
    newTaskTitle = ""
    newTaskEffort = nil
    isSubmittingNewTask = false
    registerInteraction()
  }

  @discardableResult
  func selectNewTaskEffortFromKeyboard(_ rawValue: Int) -> Bool {
    guard isCreatingTask, !isSubmittingNewTask,
      let effort = Effort(rawValue: rawValue)
    else { return false }
    newTaskEffort = effort
    return true
  }

  func moveNewTaskEffortSelection(by offset: Int) {
    guard isCreatingTask, !isSubmittingNewTask else { return }
    let current = newTaskEffort?.rawValue ?? (offset > 0 ? 0 : 5)
    newTaskEffort = Effort(rawValue: min(4, max(1, current + offset)))
  }

  var onKeyboardSecondaryRequested: ((SecondaryPanelContext) -> Void)?
  var onReturnToMain: (() -> Void)?

  func openSecondaryFromControl(_ context: SecondaryPanelContext) {
    onKeyboardSecondaryRequested?(context)
  }

  func registerInteraction() {
    onInteraction?()
  }

  func requestSecondary(_ context: SecondaryPanelContext) {
    if case .task(let id) = context {
      guard snapshot.activeTasks.contains(where: { $0.id == id }) else {
        assertionFailure("Requested Secondary context for an unknown task ID")
        return
      }
    }
    onInteraction?()
    onSecondaryRequested?(context)
  }

  func updateTaskRows(_ rows: [MainTaskRowGeometry]) {
    onTaskRowsChanged?(rows)
  }

  func updateQuickNotesFrame(_ frame: CGRect?) {
    onQuickNotesFrameChanged?(frame)
  }

  func updateSecondaryCollapseStripFrame(_ frame: CGRect?) {
    onSecondaryCollapseStripFrameChanged?(frame)
  }

  func updateQuickNoteRows(_ rows: [MainTaskRowGeometry]) {
    onQuickNoteRowsChanged?(rows)
  }

  func updateStepRows(_ rows: [MainTaskRowGeometry]) {
    onStepRowsChanged?(rows)
  }

  func updateStepExclusions(_ exclusions: [UUID: [CGRect]]) {
    onStepExclusionsChanged?(exclusions)
  }

  func routedTaskHover(_ taskID: UUID) {
    InputDiagnostics.record("hover task=\(taskID.uuidString)")
    requestSecondary(.task(id: taskID))
  }

  func routedQuickNotesHover() {
    InputDiagnostics.record("context=quickNotes")
    requestSecondary(.quickNotes)
  }

  func routedSecondaryCollapseStrip() {
    InputDiagnostics.record("context=secondaryCollapseStrip clearSecondary")
    clearSecondary()
  }

  func routedTaskDragChanged(taskID: UUID, insertionIndex: Int) {
    routedTaskDragID = taskID
    routedTaskInsertionIndex = insertionIndex
  }

  func routedTaskDragCommitted(taskID: UUID, insertionIndex: Int) {
    reorderMainTask(draggedID: taskID, toInsertionIndex: insertionIndex)
    routedTaskDragCancelled()
  }

  func routedTaskDragCancelled() {
    routedTaskDragID = nil
    routedTaskInsertionIndex = nil
  }

  func routedNoteDragChanged(noteID: UUID, insertionIndex: Int?, taskTargetID: UUID?) {
    routedNoteDragID = noteID
    routedNoteInsertionIndex = insertionIndex
    routedNoteAttachmentTargetID = taskTargetID
  }

  func routedNoteDragCommitted(noteID: UUID, insertionIndex: Int?, taskTargetID: UUID?) {
    if let taskTargetID {
      moveQuickNote(noteID, to: taskTargetID)
    } else if let insertionIndex {
      reorderQuickNote(draggedID: noteID, toInsertionIndex: insertionIndex)
    }
    routedNoteDragCancelled()
  }

  func routedNoteDragCancelled() {
    routedNoteDragID = nil
    routedNoteInsertionIndex = nil
    routedNoteAttachmentTargetID = nil
  }

  func routedStepDragChanged(stepID: UUID, insertionIndex: Int) {
    routedStepDragID = stepID
    routedStepInsertionIndex = insertionIndex
  }

  func routedStepDragCommitted(stepID: UUID, insertionIndex: Int) {
    guard let taskID = secondaryContext?.taskID else {
      routedStepDragCancelled()
      return
    }
    reorderStep(
      mainTaskID: taskID,
      draggedID: stepID,
      toInsertionIndex: insertionIndex
    )
    routedStepDragCancelled()
  }

  func routedStepDragCancelled() {
    routedStepDragID = nil
    routedStepInsertionIndex = nil
  }

  func clearSecondary() {
    onSecondaryCleared?()
  }

  func setQuickNoteDraft(_ body: String) {
    quickNoteDraft = body
    registerInteraction()
    scheduleDraftSave(
      body: body,
      attributes: quickNoteDraftAttributes,
      revision: draftRevision
    )
  }

  func setQuickNoteDraft(_ value: RichTextValue) {
    quickNoteDraft = value.text
    quickNoteDraftAttributes = value.attributes
    registerInteraction()
    scheduleDraftSave(
      body: value.text,
      attributes: value.attributes,
      revision: draftRevision
    )
  }

  private func enqueueCapture(_ operation: @escaping @MainActor () async -> Void) {
    let previous = captureTask
    captureTask = Task {
      await previous?.value
      await operation()
    }
  }

  func pasteCaptureImages(_ images: [Data]) {
    guard !images.isEmpty else { return }
    let batch = (id: UUID(), data: images)
    captureHasImages = true
    pendingImages.append(batch)
    pendingCaptureImageCount += images.count
    let revision = draftRevision
    registerInteraction()
    enqueueCapture { [self] in
      do {
        try await repository.addImages(images, to: .draft(revision: revision, body: quickNoteDraft))
        pendingImages.removeAll { $0.id == batch.id }
        pendingCaptureImageCount -= images.count
      } catch { errorMessage = error.localizedDescription }
    }
  }

  func pasteImages(_ images: [Data], into noteID: UUID) {
    registerInteraction()
    performWorkspaceWrite("Paste images") { [repository] in
      try await repository.addImages(images, to: .note(noteID))
    }
  }

  func removeAttachment(_ id: UUID) {
    performWorkspaceWrite("Remove attachment") { [repository] in
      try await repository.removeAttachment(id: id)
    }
  }

  func previewImage(_ attachment: NoteAttachment) {
    onImagePreview?(attachment)
  }

  func commitQuickNoteIfNeeded() { commitCapture(refocus: true) }

  func commitQuickNoteOnFocusLoss() { commitCapture(refocus: false) }

  private func commitCapture(refocus: Bool) {
    guard !isCommittingCapture else { return }
    draftSaveTask?.cancel()
    let body = quickNoteDraft
    let attributes = quickNoteDraftAttributes
    let revision = draftRevision
    let hasImages = captureHasImages || !pendingImages.isEmpty || !snapshot.draftAttachments.isEmpty
    guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasImages else {
      enqueueCapture { [self] in
        do {
          try await repository.clearDraft(revision: revision)
          captureCommitFailed = false
        } catch {
          captureCommitFailed = true
          errorMessage = error.localizedDescription
        }
      }
      return
    }
    isCommittingCapture = true
    enqueueCapture { [self] in
      defer { isCommittingCapture = false }
      do {
        // Retry any failed import before committing; never clear failed content.
        for batch in pendingImages {
          try await repository.addImages(batch.data, to: .draft(revision: revision, body: body))
          pendingImages.removeAll { $0.id == batch.id }
          pendingCaptureImageCount -= batch.data.count
        }
        _ = try await repository.commitDraft(
          body: body,
          attributes: attributes,
          revision: revision
        )
        quickNoteDraft = ""
        quickNoteDraftAttributes = .empty
        draftRevision = UUID()
        snapshot.draftAttachments = []
        captureHasImages = false
        captureCommitFailed = false
        if refocus { requestQuickNoteFocus() }
      } catch {
        captureCommitFailed = true
        errorMessage = error.localizedDescription
      }
    }
  }

  // Serialize edits so an older failed save cannot overwrite a later correction.
  private func performWorkspaceWrite(
    _ label: String, key: String = UUID().uuidString,
    _ operation: @escaping WorkspaceWrite
  ) {
    if !failedWrites.isEmpty { failedWrites.removeAll { $0.key == key } }
    writeGeneration &+= 1
    let generation = writeGeneration
    let previous = writeTail
    writeTail = Task { [self] in
      await previous?.value
      if !failedWrites.isEmpty { failedWrites.removeAll { $0.key == key } }
      do {
        try await operation()
      } catch {
        failedWrites.append(FailedWrite(key: key, label: label, operation: operation))
        errorMessage = error.localizedDescription
      }
      if generation == writeGeneration { writeTail = nil }
    }
  }

  func retryFailedWrite() {
    guard let failure = failedWrites.first else { return }
    if failure.key == "create-\(taskSession)" {
      createMainTask()
      return
    }
    failedWrites.removeFirst()
    performWorkspaceWrite(failure.label, key: failure.key, failure.operation)
  }

  func discardFailedWrite(id: UUID) {
    guard failedWrites.first?.id == id else { return }
    failedWrites.removeFirst()
  }

  func flushPendingWrites() async -> Bool {
    commitQuickNoteOnFocusLoss()
    await captureTask?.value
    while let pending = writeTail { await pending.value }
    return failedWrites.isEmpty && !captureCommitFailed && !isCommittingCapture && pendingImages.isEmpty
      && quickNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  func createMainTask() {
    guard isCreatingTask, !isSubmittingNewTask else { return }
    guard let effort = newTaskEffort else { return }
    let title = newTaskTitle
    guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    isSubmittingNewTask = true
    let session = taskSession
    performWorkspaceWrite("New task", key: "create-\(session)") { [weak self, repository] in
      defer {
        if self?.taskSession == session { self?.isSubmittingNewTask = false }
      }
      _ = try await repository.createMainTask(title: title, effort: effort)
      self?.remindersSync.localCoreChanged()
      guard let self, self.taskSession == session else { return }
      self.newTaskTitle = ""
      self.newTaskEffort = nil
      self.isCreatingTask = false
    }
  }

  func updateMainTask(
    id: UUID,
    title: String? = nil,
    effort: Effort? = nil,
    description: String? = nil,
    descriptionAttributes: RichTextAttributes? = nil,
    style: ItemStyle? = nil
  ) {
    performWorkspaceWrite("Task edit", key: "task-\(id)-\(title != nil)-\(description != nil)-\(effort != nil)-\(style != nil)") { [weak self, repository] in
      let renamed = try await repository.updateMainTask(
        id: id,
        title: title,
        effort: effort,
        description: description,
        descriptionAttributes: descriptionAttributes,
        style: style
      )
      if renamed { self?.remindersSync.localCoreChanged() }
    }
  }

  func updateMainTaskDescription(id: UUID, value: RichTextValue) {
    updateMainTask(
      id: id,
      description: value.text,
      descriptionAttributes: value.attributes
    )
  }

  func setMainTaskReminderExcluded(_ id: UUID, excluded: Bool) {
    performWorkspaceWrite("Reminder preference", key: "excluded-\(id)") { [repository] in
      try await repository.setMainTaskReminderExcluded(id: id, excluded: excluded)
    }
  }

  func completeMainTask(_ id: UUID) {
    performWorkspaceWrite("Complete task", key: "complete-\(id)") { [weak self, repository] in
      try await repository.completeMainTask(id: id)
      self?.remindersSync.localCoreChanged()
    }
  }

  func deleteMainTask(_ id: UUID) {
    performWorkspaceWrite("Delete task", key: "delete-\(id)") { [weak self, repository] in
      try await repository.softDeleteMainTask(id: id)
      self?.remindersSync.localCoreChanged()
    }
  }

  func reorderMainTask(draggedID: UUID, before targetID: UUID) {
    guard
      let ids = ReorderLogic.moving(
        snapshot.activeTasks.map(\.id),
        draggedID: draggedID,
        before: targetID
      )
    else { return }
    performWorkspaceWrite("Task order", key: "taskOrder") { [repository] in
      try await repository.reorderMainTasks(ids: ids)
    }
  }

  func reorderMainTask(draggedID: UUID, toInsertionIndex: Int) {
    guard
      let ids = ReorderLogic.moving(
        snapshot.activeTasks.map(\.id),
        draggedID: draggedID,
        toInsertionIndex: toInsertionIndex
      )
    else { return }
    performWorkspaceWrite("Task order", key: "taskOrder") { [repository] in
      try await repository.reorderMainTasks(ids: ids)
    }
  }

  func createStep(mainTaskID: UUID, title: String) {
    performWorkspaceWrite("New step") { [repository] in
      _ = try await repository.createStep(mainTaskID: mainTaskID, title: title)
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
  ) {
    performWorkspaceWrite("Step edit", key: "step-\(id)-\(title != nil)-\(notes != nil)-\(isCompleted != nil)-\(style != nil)") { [repository] in
      try await repository.updateStep(
        id: id,
        title: title,
        titleAttributes: titleAttributes,
        notes: notes,
        notesAttributes: notesAttributes,
        isCompleted: isCompleted,
        style: style
      )
    }
  }

  func updateStepTitle(id: UUID, value: RichTextValue) {
    updateStep(id: id, title: value.text, titleAttributes: value.attributes)
  }

  func updateStepNotes(id: UUID, value: RichTextValue) {
    updateStep(id: id, notes: value.text, notesAttributes: value.attributes)
  }

  func deleteStep(_ id: UUID) {
    performWorkspaceWrite("Delete step", key: "deleteStep-\(id)") { [repository] in
      try await repository.softDeleteStep(id: id)
    }
  }

  func reorderStep(mainTaskID: UUID, draggedID: UUID, before targetID: UUID) {
    guard let current = snapshot.stepsByTask[mainTaskID],
      let ids = ReorderLogic.moving(
        current.map(\.id),
        draggedID: draggedID,
        before: targetID
      )
    else { return }
    performWorkspaceWrite("Step order", key: "stepOrder-\(mainTaskID)") { [repository] in
      try await repository.reorderSteps(mainTaskID: mainTaskID, ids: ids)
    }
  }

  func reorderStep(mainTaskID: UUID, draggedID: UUID, toInsertionIndex: Int) {
    guard let current = snapshot.stepsByTask[mainTaskID],
      let ids = ReorderLogic.moving(
        current.map(\.id),
        draggedID: draggedID,
        toInsertionIndex: toInsertionIndex
      )
    else { return }
    performWorkspaceWrite("Step order", key: "stepOrder-\(mainTaskID)") { [repository] in
      try await repository.reorderSteps(mainTaskID: mainTaskID, ids: ids)
    }
  }

  func updateNoteTitle(id: UUID, title: String?) {
    performWorkspaceWrite("Note title", key: "noteTitle-\(id)") { [repository] in
      try await repository.updateNoteTitle(id: id, title: title)
    }
  }

  func updateNoteBody(id: UUID, body: String) {
    performWorkspaceWrite("Note body", key: "noteBody-\(id)") { [repository] in
      try await repository.updateNoteBody(id: id, body: body)
    }
  }

  func updateNoteBody(id: UUID, value: RichTextValue) {
    performWorkspaceWrite("Note body", key: "noteBody-\(id)") { [repository] in
      try await repository.updateNoteBody(
        id: id,
        body: value.text,
        attributes: value.attributes
      )
    }
  }

  func storeReminderSettings(_ settings: ReminderSettings) {
    reminderSettings = settings
    performWorkspaceWrite("Reminder settings", key: "settings") { [repository] in
      try await repository.storeReminderSettings(settings)
    }
  }

  func setRemindersEnabled(_ enabled: Bool) {
    var settings = reminderSettings
    settings.isEnabled = enabled
    if enabled, settings.pausedUntil.map({ $0 <= Date() }) == true {
      settings.pausedUntil = nil
    }
    storeReminderSettings(settings)
  }

  func setReminderFrequency(_ frequency: ReminderFrequency) {
    var settings = reminderSettings
    if case .custom(let interval) = frequency {
      let normalized = ReminderMinuteRange.interval(for: Int(interval / 60))
      settings.frequency = .custom(normalized)
      settings.customInterval = normalized
    } else {
      settings.frequency = frequency
    }
    storeReminderSettings(settings)
  }

  func setReminderCustomInterval(minutes: Int) {
    let interval = ReminderMinuteRange.interval(for: minutes)
    var settings = reminderSettings
    settings.customInterval = interval
    settings.frequency = .custom(interval)
    storeReminderSettings(settings)
  }

  func pauseReminders(_ preset: ReminderPausePreset) {
    var settings = reminderSettings
    settings.pausedUntil = preset.pausedUntil(from: Date())
    storeReminderSettings(settings)
  }

  func pauseReminders(minutes: Int) {
    var settings = reminderSettings
    settings.pausedUntil = Date().addingTimeInterval(
      TimeInterval(ReminderMinuteRange.clamped(minutes) * 60)
    )
    storeReminderSettings(settings)
  }

  func resumeReminders() {
    var settings = reminderSettings
    settings.pausedUntil = nil
    storeReminderSettings(settings)
  }

  func deleteNote(_ id: UUID) {
    performWorkspaceWrite("Delete note", key: "deleteNote-\(id)") { [repository] in
      try await repository.softDeleteNote(id: id)
    }
  }

  func reorderQuickNote(draggedID: UUID, before targetID: UUID) {
    guard
      let ids = ReorderLogic.moving(
        snapshot.quickNotes.map(\.id),
        draggedID: draggedID,
        before: targetID
      )
    else { return }
    performWorkspaceWrite("Note order", key: "noteOrder") { [repository] in
      try await repository.reorderQuickNotes(ids: ids)
    }
  }

  func reorderQuickNote(draggedID: UUID, toInsertionIndex: Int) {
    guard
      let ids = ReorderLogic.moving(
        snapshot.quickNotes.map(\.id),
        draggedID: draggedID,
        toInsertionIndex: toInsertionIndex
      )
    else { return }
    performWorkspaceWrite("Note order", key: "noteOrder") { [repository] in
      try await repository.reorderQuickNotes(ids: ids)
    }
  }

  func moveQuickNote(_ noteID: UUID, to taskID: UUID) {
    performWorkspaceWrite("Move note", key: "move-\(noteID)") { [repository] in
      try await repository.moveQuickNote(id: noteID, to: taskID)
    }
  }

  func handleDrop(_ payload: String, on taskID: UUID) -> Bool {
    if let noteID = Self.payloadID(payload, prefix: "note:") {
      moveQuickNote(noteID, to: taskID)
      return true
    }
    if let taskIDToMove = Self.payloadID(payload, prefix: "task:") {
      reorderMainTask(draggedID: taskIDToMove, before: taskID)
      return true
    }
    return false
  }

  func handleQuickNoteDrop(_ payload: String, on noteID: UUID) -> Bool {
    guard let draggedID = Self.payloadID(payload, prefix: "note:") else { return false }
    reorderQuickNote(draggedID: draggedID, before: noteID)
    return true
  }

  func handleStepDrop(_ payload: String, taskID: UUID, on stepID: UUID) -> Bool {
    guard let draggedID = Self.payloadID(payload, prefix: "step:") else { return false }
    reorderStep(mainTaskID: taskID, draggedID: draggedID, before: stepID)
    return true
  }

  private func apply(_ newSnapshot: WorkspaceSnapshot) {
    snapshot = newSnapshot
    if !loadedInitialDraft {
      loadedInitialDraft = true
      if let draft = newSnapshot.draft {
        quickNoteDraft = draft.body
        quickNoteDraftAttributes = draft.bodyRichTextAttributes
        draftRevision = draft.revision
        captureHasImages = !newSnapshot.draftAttachments.isEmpty
      }
    }
    reminderSettings = newSnapshot.reminderSettings
    onWorkspaceSnapshotChanged?(newSnapshot)
  }

  private func scheduleDraftSave(
    body: String,
    attributes: RichTextAttributes,
    revision: UUID
  ) {
    draftSaveTask?.cancel()
    draftSaveTask = Task { [weak self, repository] in
      do {
        try await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        self?.enqueueCapture { [weak self, repository] in
          do {
            try await repository.saveDraft(
              body: body,
              attributes: attributes,
              revision: revision
            )
          }
          catch { self?.errorMessage = error.localizedDescription }
        }
      } catch is CancellationError {
      } catch {
        self?.errorMessage = error.localizedDescription
      }
    }
  }

  private static func payloadID(_ payload: String, prefix: String) -> UUID? {
    guard payload.hasPrefix(prefix) else { return nil }
    return UUID(uuidString: String(payload.dropFirst(prefix.count)))
  }
}

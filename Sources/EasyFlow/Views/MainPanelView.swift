import SwiftUI

struct MainPanelView: View {
  @ObservedObject var model: AppShellViewModel
  @State private var discardID: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let change = model.unsavedChange {
        HStack {
          Text("Unsaved: \(change)").font(.caption)
          Spacer()
          Button("Retry") { model.retryFailedWrite() }
          Button("Discard…", role: .destructive) { discardID = model.unsavedChangeID }
            .confirmationDialog("Discard this unsaved change?", isPresented: Binding(
              get: { discardID != nil },
              set: { if !$0 { discardID = nil } }
            ), titleVisibility: .visible, presenting: discardID) { id in
              Button("Discard", role: .destructive) { model.discardFailedWrite(id: id) }
              Button("Cancel", role: .cancel) {}
            }
        }
      }
      quickNotes
      mainTasks
      collapseStripAndRecentlyCompleted
      Spacer(minLength: 4)
      footer
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .coordinateSpace(name: MainPanelCoordinateSpace.name)
    .easyFlowPanelSurface(model.appearanceMode, translucent: model.usesTranslucentBackground)
    .tint(EasyFlowBrand.indigo)
    .onPreferenceChange(MainTaskGeometryPreferenceKey.self) { geometries in
      model.updateTaskRows(Array(geometries.values))
    }
    .onPreferenceChange(QuickNotesGeometryPreferenceKey.self) {
      model.updateQuickNotesFrame($0)
    }
    .onPreferenceChange(SecondaryCollapseStripGeometryPreferenceKey.self) {
      model.updateSecondaryCollapseStripFrame($0)
    }
    .onPreferenceChange(QuickNoteRowGeometryPreferenceKey.self) { geometries in
      model.updateQuickNoteRows(Array(geometries.values))
    }
    .alert(
      "EasyFlow",
      isPresented: Binding(
        get: { model.errorMessage != nil },
        set: { if !$0 { model.errorMessage = nil } }
      )
    ) {
      Button("OK") { model.errorMessage = nil }
    } message: {
      Text(model.errorMessage ?? "Unknown error")
    }
  }

  private var quickNotes: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button { model.openSecondaryFromControl(.quickNotes) } label: {
        Label("Quick Notes", systemImage: "square.and.pencil").font(.headline)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Open Quick Notes")
      QuickNoteCaptureEditor(
        text: Binding(
          get: { model.quickNoteDraft },
          set: { model.setQuickNoteDraft($0) }
        ),
        attributes: Binding(
          get: { model.quickNoteDraftAttributes },
          set: { model.quickNoteDraftAttributes = $0 }
        ),
        focusRequestID: model.focusRequestID,
        onCommit: model.commitQuickNoteIfNeeded,
        onFocusLost: model.commitQuickNoteOnFocusLoss,
        onPasteImages: model.pasteCaptureImages
      )
      .disabled(model.isCommittingCapture)
      .frame(minHeight: 76, maxHeight: 110)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
      NoteAttachmentsView(attachments: model.snapshot.draftAttachments, model: model, height: 64)
      if model.pendingCaptureImageCount > 0 { Text("Saving images…").font(.caption).foregroundStyle(.secondary) }
      if !model.snapshot.quickNotes.isEmpty {
        ScrollView {
          LazyVStack(spacing: 3) {
            ForEach(Array(model.snapshot.quickNotes.enumerated()), id: \.element.id) {
              index, note in
              if model.routedNoteInsertionIndex == index { ReorderInsertionBar() }
              CompactQuickNoteRow(note: note, model: model)
                .opacity(model.routedNoteDragID == note.id ? 0.55 : 1)
            }
            if model.routedNoteInsertionIndex == model.snapshot.quickNotes.count {
              ReorderInsertionBar()
            }
          }
        }
        .frame(maxHeight: 112)
      }
    }
    .contentShape(Rectangle())
    .background {
      GeometryReader { proxy in
        Color.clear.preference(
          key: QuickNotesGeometryPreferenceKey.self,
          value: proxy.frame(in: .named(MainPanelCoordinateSpace.name))
        )
      }
    }
  }

  private var mainTasks: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Main Tasks").font(.headline)
        Spacer()
        Button {
          InputDiagnostics.record("newTask button action reached")
          model.toggleNewTaskCreation()
        } label: {
          Label("New Task", systemImage: "plus").font(.caption)
        }
        .buttonStyle(.plain)
      }
      if model.isCreatingTask { NewTaskComposer(model: model) }
      if model.snapshot.activeTasks.isEmpty {
        Text("No active tasks")
          .font(.callout)
          .foregroundStyle(.secondary)
          .padding(.vertical, 8)
      } else {
        ScrollView {
          LazyVStack(spacing: model.mainTaskDensity.taskRowSpacing) {
            ForEach(Array(model.snapshot.activeTasks.enumerated()), id: \.element.id) {
              index, task in
              if model.routedTaskInsertionIndex == index { ReorderInsertionBar() }
              MainTaskRow(task: task, model: model, density: model.mainTaskDensity)
                .opacity(model.routedTaskDragID == task.id ? 0.55 : 1)
            }
            if model.routedTaskInsertionIndex == model.snapshot.activeTasks.count {
              ReorderInsertionBar()
            }
          }
        }
        .frame(maxHeight: 320)
      }
    }
  }

  private var recentlyCompleted: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("Recently Completed").font(.headline)
      if model.snapshot.recentlyCompleted.isEmpty {
        Text("Nothing completed yet").font(.callout).foregroundStyle(.secondary)
      } else {
        ForEach(model.snapshot.recentlyCompleted) { task in
          Label(task.title, systemImage: "checkmark.circle.fill")
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
    }
    .contentShape(Rectangle())
  }

  private var collapseStripAndRecentlyCompleted: some View {
    VStack(alignment: .leading, spacing: 0) {
      secondaryCollapseStrip
      recentlyCompleted
    }
  }

  private var secondaryCollapseStrip: some View {
    Color.clear
      .frame(maxWidth: .infinity)
      .frame(height: 22)
      .contentShape(Rectangle())
      .background {
        GeometryReader { proxy in
          Color.clear.preference(
            key: SecondaryCollapseStripGeometryPreferenceKey.self,
            value: proxy.frame(in: .named(MainPanelCoordinateSpace.name))
          )
        }
      }
  }

  private var footer: some View {
    HStack {
      EasyFlowMark()
      Spacer()
      SettingsGearButton(model: model)
    }
  }
}

private struct SettingsGearButton: View {
  @ObservedObject var model: AppShellViewModel
  @ObservedObject var updates: SoftwareUpdateService

  init(model: AppShellViewModel) {
    self.model = model
    updates = model.updates
  }

  var body: some View {
    Button {
      InputDiagnostics.record("settings button action reached")
      model.isSettingsPresented = true
    } label: {
      Image(systemName: "gearshape")
        .overlay(alignment: .topTrailing) {
          if updates.hasNewBadge {
            Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: 4, y: -3)
              .accessibilityHidden(true)
          }
        }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(updates.hasNewBadge ? "Settings, update available" : "Settings")
  }
}

private struct NewTaskComposer: View {
  @ObservedObject var model: AppShellViewModel
  @FocusState private var focusedField: NewTaskFocusField?

  private enum NewTaskFocusField: Hashable {
    case title
    case effort
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField("Task title", text: $model.newTaskTitle)
        .textFieldStyle(.roundedBorder)
        .focused($focusedField, equals: .title)
        .onSubmit { model.createMainTask() }
      HStack {
        Text(NewTaskEffortSelectionPresentation.label)
          .font(.caption)
          .foregroundStyle(.secondary)
        NewTaskEffortStrip(
          model: model,
          isFocused: focusedField == .effort,
          onPointerSelection: { focusedField = .title }
        )
          .focused($focusedField, equals: .effort)
        Spacer()
        Button("Add") { model.createMainTask() }
          .disabled(
            model.newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || model.newTaskEffort == nil
          )
      }
    }
    .padding(10)
    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    .onAppear { focusedField = .title }
    .onChange(of: model.newTaskTitleFocusRequestID) { _, _ in
      focusedField = .title
    }
    .disabled(model.isSubmittingNewTask)
    .onExitCommand { model.cancelNewTaskCreation() }
  }
}

private struct NewTaskEffortStrip: View {
  @ObservedObject var model: AppShellViewModel
  let isFocused: Bool
  let onPointerSelection: () -> Void

  var body: some View {
    HStack(spacing: 4) {
      ForEach(Effort.allCases, id: \.rawValue) { effort in
        Button(effort.pickerLabel) {
          model.newTaskEffort = effort
          onPointerSelection()
        }
          .buttonStyle(.bordered)
          .tint(model.newTaskEffort == effort ? .accentColor : .secondary)
          .fontWeight(model.newTaskEffort == effort ? .bold : .regular)
          .overlay {
            RoundedRectangle(cornerRadius: 6)
              .stroke(model.newTaskEffort == effort ? Color.accentColor : .clear, lineWidth: 1.5)
          }
          .accessibilityLabel("Set effort to \(effort.rawValue) of 4")
          .accessibilityValue(model.newTaskEffort == effort ? "Selected" : "Not selected")
      }
    }
    .padding(4)
    .focusable()
    .overlay {
      RoundedRectangle(cornerRadius: 7)
        .stroke(
          isFocused ? Color.accentColor.opacity(0.55) : .clear,
          lineWidth: 1
        )
    }
    .onKeyPress { press in
      switch press.key {
      case .leftArrow:
        model.moveNewTaskEffortSelection(by: -1)
        return .handled
      case .rightArrow:
        model.moveNewTaskEffortSelection(by: 1)
        return .handled
      case .return:
        model.createMainTask()
        return .handled
      case .escape:
        model.cancelNewTaskCreation()
        return .handled
      default:
        guard let rawValue = Int(press.characters),
          model.selectNewTaskEffortFromKeyboard(rawValue)
        else { return .ignored }
        return .handled
      }
    }
  }
}

private struct MainTaskRow: View {
  let task: MainTask
  @ObservedObject var model: AppShellViewModel
  let density: MainTaskDensity
  @State private var isDropTarget = false
  private var taskIndex: Int { model.snapshot.activeTasks.firstIndex(where: { $0.id == task.id }) ?? 0 }

  var body: some View {
    HStack(spacing: 8) {
      Button {
        model.completeMainTask(task.id)
      } label: {
        Image(systemName: "circle")
      }
      .buttonStyle(.plain)
      .accessibilityLabel(AccessibilityNames.completeTask(task.title))
      Button { model.openSecondaryFromControl(.task(id: task.id)) } label: {
        HStack {
          StyledLabel(task.title, style: task.style).lineLimit(2)
          Spacer(minLength: 6)
        }
        .contentShape(Rectangle())
        .accessibilityLabel(task.title)
        .accessibilityHint("Open task details.")
        .background {
          GeometryReader { proxy in
            Color.clear.preference(
              key: MainTaskGeometryPreferenceKey.self,
              value: [
                task.id: MainTaskRowGeometry(
                  taskID: task.id,
                  rowFrame: .null,
                  reorderFrame: proxy.frame(in: .named(MainPanelCoordinateSpace.name))
                )
              ]
            )
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Open task: \(task.title)")
      EffortIndicator(effort: task.effort)
      Menu { taskActions } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 20)
        .accessibilityLabel("Task actions: \(task.title)")
    }
    .padding(.horizontal, 9)
    .padding(.vertical, density.taskRowVerticalPadding)
    .background(
      isDropTarget || model.routedNoteAttachmentTargetID == task.id
        ? Color.accentColor.opacity(0.18) : Color.clear,
      in: RoundedRectangle(cornerRadius: 9)
    )
    .contentShape(Rectangle())
    .background {
      GeometryReader { proxy in
        Color.clear.preference(
          key: MainTaskGeometryPreferenceKey.self,
          value: [
            task.id: MainTaskRowGeometry(
              taskID: task.id,
              rowFrame: proxy.frame(in: .named(MainPanelCoordinateSpace.name)),
              reorderFrame: .null
            )
          ]
        )
      }
    }
    .workspaceDrop(isTargeted: $isDropTarget) {
      guard $0.hasPrefix("note:") else { return false }
      return model.handleDrop($0, on: task.id)
    }
    .contextMenu { taskActions }
  }

  @ViewBuilder private var taskActions: some View {
    AppearanceMenu(style: task.style) { model.updateMainTask(id: task.id, style: $0) }
    Button(task.remindersExcluded ? "Include in reminder banners" : "Exclude from reminder banners") {
      model.setMainTaskReminderExcluded(task.id, excluded: !task.remindersExcluded)
    }
    Button("Move Up") { model.reorderMainTask(draggedID: task.id, toInsertionIndex: max(0, taskIndex - 1)) }
      .disabled(taskIndex == 0)
    Button("Move Down") { model.reorderMainTask(draggedID: task.id, toInsertionIndex: taskIndex + 2) }
      .disabled(taskIndex >= model.snapshot.activeTasks.count - 1)
    Divider()
    Button("Delete", role: .destructive) { model.deleteMainTask(task.id) }
  }
}

struct EffortIndicator: View {
  let effort: Effort?

  var body: some View {
    Group {
      if let effort {
        HStack(spacing: 2) {
          ForEach(1...4, id: \.self) { value in
            Circle()
              .fill(
                value <= effort.rawValue
                  ? Color.accentColor : Color.secondary.opacity(0.2)
              )
              .frame(width: 5, height: 5)
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Effort \(effort.rawValue) of 4")
      } else {
        Text("?")
          .font(.caption.weight(.bold))
          .foregroundStyle(.secondary)
          .help("Effort not set")
          .accessibilityLabel("Effort not set")
      }
    }
  }
}

private struct CompactQuickNoteRow: View {
  let note: WorkspaceNote
  @ObservedObject var model: AppShellViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 7) {
      VStack(alignment: .leading, spacing: 1) {
        Text(note.displayTitle).font(.callout.weight(.medium)).lineLimit(1)
        Text(note.preview).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 4)
      Button("Open") { model.openSecondaryFromControl(.quickNotes) }
        .accessibilityLabel("Open Quick Notes: \(note.displayTitle)")
      }
      .background {
        GeometryReader { proxy in
          let frame = proxy.frame(in: .named(MainPanelCoordinateSpace.name))
          Color.clear.preference(key: QuickNoteRowGeometryPreferenceKey.self,
            value: [note.id: MainTaskRowGeometry(taskID: note.id, rowFrame: .null, reorderFrame: frame)])
        }
      }
      NoteAttachmentsView(attachments: model.snapshot.attachmentsByNote[note.id] ?? [], model: model, height: 38, allowsRemoval: false)
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 5)
    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    .contentShape(Rectangle())
    .accessibilityElement(children: .contain)
    .accessibilityLabel(note.displayTitle)
    .accessibilityHint("Drag to reorder or attach to a Main Task.")
    .background {
      GeometryReader { proxy in
        let frame = proxy.frame(in: .named(MainPanelCoordinateSpace.name))
        Color.clear.preference(
          key: QuickNoteRowGeometryPreferenceKey.self,
          value: [
            note.id: MainTaskRowGeometry(
              taskID: note.id,
              rowFrame: frame,
              reorderFrame: .null
            )
          ]
        )
      }
    }
    .contextMenu {
      Button("Delete", role: .destructive) { model.deleteNote(note.id) }
    }
  }
}

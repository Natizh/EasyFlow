import Foundation

enum SecondaryPanelContext: Equatable, Sendable {
  case quickNotes
  case task(id: UUID)
}

extension SecondaryPanelContext {
  var taskID: UUID? {
    if case .task(let id) = self { return id }
    return nil
  }
}

enum PointerRegion: Equatable, Sendable {
  case activationEdge
  case main
  case secondary
  case bridge
  case outside

  var isInsideEasyFlow: Bool {
    self != .outside
  }
}

enum PanelTimer: Equatable, Hashable, Sendable {
  case activationDwell
  case secondaryDismissal
  case mainDismissal
}

struct PanelTiming: Equatable, Sendable {
  var activationDwell: TimeInterval = 0.300
  var secondaryDismissalGrace: TimeInterval = 0.250
  var mainDismissalGrace: TimeInterval = 0.180
}

enum PanelInteractionState: Equatable, Sendable {
  case hidden
  case dwelling
  case mainVisible(isEngaged: Bool)
  case secondaryVisible(context: SecondaryPanelContext)
  case closingSecondary(context: SecondaryPanelContext)
  case closingMain(previousContext: SecondaryPanelContext?)

  var isMainPresented: Bool {
    self != .hidden && self != .dwelling
  }

  var isSecondaryPresented: Bool {
    switch self {
    case .secondaryVisible, .closingSecondary:
      true
    case .hidden, .dwelling, .mainVisible, .closingMain:
      false
    }
  }
}

enum PanelSpacePresentation: Equatable, Sendable {
  case hidden
  case main
  case mainAndSecondary(SecondaryPanelContext)
}

enum PanelEvent: Equatable, Sendable {
  case auxiliaryPresentationChanged(Bool)
  case activeSpaceChanged
  case keyboardNavigation
  case pointerNavigation
  case applicationDeactivated
  case dismissWorkspace
  case pointerChanged(PointerRegion)
  case activationDwellElapsed
  case userInteracted
  case requestSecondary(SecondaryPanelContext)
  case openFromReminder(SecondaryPanelContext)
  case clearSecondary
  case secondaryDismissalElapsed
  case mainDismissalElapsed
}

enum PanelCommand: Equatable, Sendable {
  case schedule(timer: PanelTimer, after: TimeInterval)
  case cancel(timer: PanelTimer)
  case showMain
  case focusQuickNote
  case hideMain(restoreFocus: Bool)
  case showSecondary(SecondaryPanelContext)
  case hideSecondary
  case reconcileActiveSpace(PanelSpacePresentation)
}

struct PanelStateMachine: Equatable, Sendable {
  private(set) var state: PanelInteractionState = .hidden
  let timing: PanelTiming
  private var auxiliaryIsPresented = false
  private var deferredReminder: UUID?

  mutating func takeDeferredReminder(activeIDs: [UUID]) -> UUID? {
    guard !auxiliaryIsPresented else { return nil }
    defer { deferredReminder = nil }
    guard let id = deferredReminder, activeIDs.contains(id) else { return nil }
    return id
  }
  private var keyboardNavigationIsActive = false

  init(timing: PanelTiming = PanelTiming()) {
    self.timing = timing
  }

  init(timing: PanelTiming, preserving state: PanelInteractionState, auxiliaryIsPresented: Bool) {
    self.timing = timing
    self.auxiliaryIsPresented = auxiliaryIsPresented
    switch state {
    case .dwelling: self.state = .hidden
    case .closingMain: self.state = .mainVisible(isEngaged: true)
    case .closingSecondary(let context): self.state = .secondaryVisible(context: context)
    default: self.state = state
    }
  }

  func stabilized(auxiliaryIsPresented: Bool) -> PanelStateMachine {
    var result = PanelStateMachine(
      timing: timing, preserving: state, auxiliaryIsPresented: auxiliaryIsPresented
    )
    result.keyboardNavigationIsActive = keyboardNavigationIsActive
    result.deferredReminder = deferredReminder
    return result
  }

  mutating func handle(_ event: PanelEvent) -> [PanelCommand] {
    if event == .pointerNavigation {
      keyboardNavigationIsActive = false
      return []
    }
    if event == .applicationDeactivated {
      guard keyboardNavigationIsActive else { return [] }
      keyboardNavigationIsActive = false
      state = .hidden
      return [.cancel(timer: .activationDwell), .cancel(timer: .secondaryDismissal),
        .cancel(timer: .mainDismissal), .hideMain(restoreFocus: false)]
    }
    if event == .dismissWorkspace {
      deferredReminder = nil
      keyboardNavigationIsActive = false
      state = .hidden
      return [.cancel(timer: .activationDwell), .cancel(timer: .secondaryDismissal),
        .cancel(timer: .mainDismissal), .hideMain(restoreFocus: true)]
    }
    if event == .keyboardNavigation {
      keyboardNavigationIsActive = true
      switch state {
      case .closingSecondary(let context): state = .secondaryVisible(context: context)
      case .closingMain: state = .mainVisible(isEngaged: true)
      default: break
      }
      return [.cancel(timer: .secondaryDismissal), .cancel(timer: .mainDismissal)]
    }
    if keyboardNavigationIsActive {
      switch event {
      case .pointerChanged(.outside), .secondaryDismissalElapsed, .mainDismissalElapsed: return []
      default: break
      }
    }
    if event == .activeSpaceChanged {
      keyboardNavigationIsActive = false
      let presentation: PanelSpacePresentation
      switch state {
      case .hidden, .dwelling:
        state = .hidden
        presentation = .hidden
      case .mainVisible, .closingMain:
        state = .mainVisible(isEngaged: true)
        presentation = .main
      case .secondaryVisible(let context), .closingSecondary(let context):
        state = .secondaryVisible(context: context)
        presentation = .mainAndSecondary(context)
      }
      return [
        .cancel(timer: .activationDwell),
        .cancel(timer: .secondaryDismissal),
        .cancel(timer: .mainDismissal),
        .reconcileActiveSpace(presentation),
      ]
    }
    if case .auxiliaryPresentationChanged(let presented) = event {
      auxiliaryIsPresented = presented
      if presented {
        switch state {
        case .closingSecondary(let context): state = .secondaryVisible(context: context)
        case .closingMain, .mainVisible: state = .mainVisible(isEngaged: true)
        default: break
        }
        return [.cancel(timer: .activationDwell), .cancel(timer: .mainDismissal), .cancel(timer: .secondaryDismissal)]
      }
      return []
    }
    if auxiliaryIsPresented {
      if case .openFromReminder(.task(let id)) = event { deferredReminder = id }
      return []
    }
    if case .openFromReminder(let context) = event {
      state = .secondaryVisible(context: context)
      return [
        .cancel(timer: .activationDwell),
        .cancel(timer: .secondaryDismissal),
        .cancel(timer: .mainDismissal),
        .showMain,
        .showSecondary(context),
      ]
    }
    switch (state, event) {
    case (.hidden, .pointerChanged(.activationEdge)):
      state = .dwelling
      return [.schedule(timer: .activationDwell, after: timing.activationDwell)]

    case (.hidden, _):
      return []

    case (.dwelling, .pointerChanged(.activationEdge)):
      return []

    case (.dwelling, .pointerChanged):
      state = .hidden
      return [.cancel(timer: .activationDwell)]

    case (.dwelling, .activationDwellElapsed):
      state = .mainVisible(isEngaged: false)
      return [.showMain, .focusQuickNote]

    case (.dwelling, _):
      return []

    case (.mainVisible(let isEngaged), .pointerChanged(let region)):
      return handleMainPointer(region, isEngaged: isEngaged)

    case (.mainVisible, .userInteracted):
      state = .mainVisible(isEngaged: true)
      return []

    case (.mainVisible, let .requestSecondary(context)):
      state = .secondaryVisible(context: context)
      return [.showSecondary(context)]

    case (.mainVisible, _):
      return []

    case (.secondaryVisible(let currentContext), .requestSecondary(let newContext)):
      guard currentContext != newContext else { return [] }
      state = .secondaryVisible(context: newContext)
      return [.showSecondary(newContext)]

    case (.secondaryVisible, .clearSecondary):
      state = .mainVisible(isEngaged: true)
      return [.hideSecondary]

    case (.secondaryVisible(let context), .pointerChanged(.outside)):
      state = .closingSecondary(context: context)
      return [
        .schedule(
          timer: .secondaryDismissal,
          after: timing.secondaryDismissalGrace
        )
      ]

    case (.secondaryVisible, .pointerChanged),
      (.secondaryVisible, .userInteracted):
      return []

    case (.secondaryVisible, _):
      return []

    case (.closingSecondary(let context), .pointerChanged(let region))
    where region.isInsideEasyFlow:
      state = .secondaryVisible(context: context)
      return [.cancel(timer: .secondaryDismissal)]

    case (.closingSecondary, .requestSecondary(let context)):
      state = .secondaryVisible(context: context)
      return [
        .cancel(timer: .secondaryDismissal),
        .showSecondary(context),
      ]

    case (.closingSecondary, .clearSecondary):
      state = .mainVisible(isEngaged: true)
      return [
        .cancel(timer: .secondaryDismissal),
        .hideSecondary,
      ]

    case (.closingSecondary(let context), .secondaryDismissalElapsed):
      state = .closingMain(previousContext: context)
      return [
        .hideSecondary,
        .schedule(timer: .mainDismissal, after: timing.mainDismissalGrace),
      ]

    case (.closingSecondary, _):
      return []

    case (.closingMain(let previousContext), .pointerChanged(let region))
    where region.isInsideEasyFlow:
      return resumeFromClosingMain(
        region: region,
        previousContext: previousContext
      )

    case (.closingMain, .requestSecondary(let context)):
      state = .secondaryVisible(context: context)
      return [
        .cancel(timer: .mainDismissal),
        .showSecondary(context),
      ]

    case (.closingMain, .mainDismissalElapsed):
      state = .hidden
      return [.hideMain(restoreFocus: true)]

    case (.closingMain, _):
      return []
    }
  }

  private mutating func handleMainPointer(
    _ region: PointerRegion,
    isEngaged: Bool
  ) -> [PanelCommand] {
    switch region {
    case .main, .secondary:
      state = .mainVisible(isEngaged: true)
      return []
    case .outside where !isEngaged:
      state = .hidden
      return [.hideMain(restoreFocus: true)]
    case .outside:
      state = .closingMain(previousContext: nil)
      return [
        .schedule(timer: .mainDismissal, after: timing.mainDismissalGrace)
      ]
    case .activationEdge, .bridge:
      return []
    }
  }

  private mutating func resumeFromClosingMain(
    region: PointerRegion,
    previousContext: SecondaryPanelContext?
  ) -> [PanelCommand] {
    if let previousContext,
      region == .secondary || region == .bridge
    {
      state = .secondaryVisible(context: previousContext)
      return [
        .cancel(timer: .mainDismissal),
        .showSecondary(previousContext),
      ]
    }

    state = .mainVisible(isEngaged: true)
    return [
      .cancel(timer: .mainDismissal),
      .showMain,
    ]
  }
}

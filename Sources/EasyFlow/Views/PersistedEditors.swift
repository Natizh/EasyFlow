import SwiftUI

struct PersistedTextField: View {
  let title: String
  let value: String
  let onSave: (String) -> Void
  @State private var text: String
  @FocusState private var isFocused: Bool
  @State private var baseline: String

  init(title: String, value: String, onSave: @escaping (String) -> Void) {
    self.title = title
    self.value = value
    self.onSave = onSave
    _text = State(initialValue: value)
    _baseline = State(initialValue: value)
  }

  var body: some View {
    TextField(title, text: $text, axis: .vertical)
      .accessibilityLabel(title)
      .fixedSize(horizontal: false, vertical: true)
      .focused($isFocused)
      .onSubmit { saveIfEdited() }
      .onDisappear { saveIfEdited() }
      .onReceive(NotificationCenter.default.publisher(for: .easyFlowFlushEditors)) { _ in
        saveIfEdited()
      }
      .onChange(of: isFocused) { wasFocused, focused in
        if wasFocused && !focused {
          if text != baseline {
            saveIfEdited()
          } else {
            text = value
            baseline = value
          }
        }
      }
      .onChange(of: value) { _, newValue in
        if !isFocused {
          text = newValue
          baseline = newValue
        }
      }
  }

  private func saveIfEdited() {
    guard text != baseline else { return }
    baseline = text
    onSave(text)
  }
}

struct PersistedTextEditor: View {
  let value: String
  let attributes: RichTextAttributes
  var minimumHeight: CGFloat = 58
  var maximumHeight: CGFloat = 180
  var label = "Note body"
  var onPasteImages: (([Data]) -> Void)? = nil
  let onSave: (String) -> Void
  var onSaveRichText: ((RichTextValue) -> Void)? = nil
  @State private var text: String
  @State private var height: CGFloat = 58

  init(value: String, minimumHeight: CGFloat = 58, maximumHeight: CGFloat = 180,
    label: String = "Note body", onPasteImages: (([Data]) -> Void)? = nil,
    attributes: RichTextAttributes = .empty,
    onSaveRichText: ((RichTextValue) -> Void)? = nil,
    onSave: @escaping (String) -> Void) {
    self.value = value
    self.attributes = attributes
    self.minimumHeight = minimumHeight
    self.maximumHeight = maximumHeight
    self.label = label
    self.onPasteImages = onPasteImages
    self.onSaveRichText = onSaveRichText
    self.onSave = onSave
    _text = State(initialValue: value)
  }

  var body: some View {
    AdaptiveTextEditor(text: $text, height: $height,
      attributes: attributes,
      minimumHeight: minimumHeight, maximumHeight: maximumHeight,
      onSave: onSave, onSaveRichText: onSaveRichText,
      label: label, onPasteImages: onPasteImages)
      .frame(height: max(minimumHeight, height))
      .background(.quaternary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
      .onChange(of: value) { _, newValue in text = newValue }
  }
}

extension Notification.Name {
  static let easyFlowFlushEditors = Notification.Name("EasyFlow.flushEditors")
}

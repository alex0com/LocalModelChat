import GueeeCore
import SwiftUI
import UIKit

/// A text view that keeps text as typed. SwiftUI's `TextEditor` turns `"` into curly quotes and
/// `--` into dashes, which breaks JSON and shell commands.
struct PlainTextEditor: UIViewRepresentable {
    @Binding var text: String
    var textStyle: UIFont.TextStyle = .body
    var monospaced = true
    var insets = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = insets
        view.textContainer.lineFragmentPadding = 0
        let size = UIFont.preferredFont(forTextStyle: textStyle).pointSize
        let font: UIFont = monospaced ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        view.font = UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font)
        view.text = text
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text { view.text = text }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }
    }
}

/// A text attachment, waiting in the composer or in a sent message: view, copy and edit it.
struct TextAttachmentEditor: View {
    var attachment: Attachment
    /// Saves the edited text in place.
    var save: (String) -> Void
    /// Sent messages: saves the edit on a new branch and asks again.
    var send: ((String) -> Void)?
    /// Composer: removes the attachment and puts its text in the message box.
    var moveToMessage: ((String) -> Void)?
    /// A reply is generating, so the sent message can't change yet.
    var isBusy = false

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            PlainTextEditor(text: $text, insets: UIEdgeInsets(top: 12, left: 16, bottom: 32, right: 16))
                .ignoresSafeArea(.container, edges: .bottom)
                .navigationTitle(attachment.name)
                .navigationSubtitle(isBusy ? "Editing is available when the reply finishes" : "\(text.count) characters")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    if let send {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Save") {
                                save(text)
                                dismiss()
                            }
                            .keyboardShortcut("s", modifiers: .command)
                            .disabled(isBusy || text == attachment.text)
                            .accessibilityHint("Changes the sent message without asking again")
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Send", systemImage: "arrow.up") {
                                send(text)
                                dismiss()
                            }
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(isBusy)
                            .accessibilityHint("Asks again with the changed text, as a new version")
                        }
                    } else {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                save(text)
                                dismiss()
                            }
                            .keyboardShortcut("s", modifiers: .command)
                            .disabled(text == attachment.text)
                        }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            UIPasteboard.general.string = text
                            copied = true
                            Haptics.success()
                        }
                        if let moveToMessage {
                            Button("Move to Message", systemImage: "text.insert") {
                                moveToMessage(text)
                                dismiss()
                            }
                            .accessibilityHint("Removes the attachment and puts its text in the message box")
                        }
                    }
                }
        }
        .onAppear { text = attachment.text ?? "" }
    }
}

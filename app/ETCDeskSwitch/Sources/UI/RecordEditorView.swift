import AppKit
import SwiftUI

struct RecordEditorView: View {
    @ObservedObject var store: AppStore
    @State private var text: String = ""
    @State private var savedSnapshot: String = ""
    @State private var editorFeedback: FeedbackMessage? = nil

    private var fileURL: URL {
        NoteStore.resolveFileURL(config: store.config)
    }

    private var hasUnsavedChanges: Bool {
        text != savedSnapshot
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text(fileURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if hasUnsavedChanges {
                        StatusPill(text: "未保存", tint: .orange, dot: true)
                            .accessibilityIdentifier("etc.editor.unsavedBadge")
                    }

                    Spacer()

                    Button("插入时间戳") {
                        let line = NoteStore.formatLine(
                            template: store.config.lineTemplate,
                            date: Date(),
                            ruleName: "自定义",
                            modeName: store.config.mode.title,
                            rssi: nil,
                            note: ""
                        )
                        let sep = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
                        text += sep + line + "\n"
                        showLocalFeedback("已插入时间戳", level: .info)
                    }
                    .accessibilityIdentifier("etc.editor.insertTimestampButton")

                    Button("外部打开") {
                        if !FileManager.default.fileExists(atPath: fileURL.path) {
                            try? NoteStore.writeText(text, to: fileURL)
                            savedSnapshot = text
                        }
                        NSWorkspace.shared.open(fileURL)
                        showLocalFeedback("已用默认编辑器打开", level: .info)
                    }
                    .accessibilityIdentifier("etc.editor.openExternalButton")

                    Button("保存") {
                        do {
                            try NoteStore.writeText(text, to: fileURL)
                            savedSnapshot = text
                            store.appendLog(kind: "编辑", summary: "已保存 \(fileURL.lastPathComponent)")
                            showLocalFeedback("已保存", level: .success, detail: fileURL.lastPathComponent)
                        } catch {
                            showLocalFeedback("保存失败", level: .error, detail: error.localizedDescription)
                        }
                    }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("etc.editor.saveButton")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.bar)

                Divider()

                TextEditor(text: $text)
                    .font(.system(size: 13, design: .monospaced))
                    .padding(8)
                    .background(Color(NSColor.textBackgroundColor))
                    .accessibilityIdentifier("etc.editor.textView")
            }

            if let fb = editorFeedback {
                FeedbackToastView(message: fb, compact: true)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        .frame(minWidth: 520, minHeight: 380)
        .animation(.easeInOut(duration: 0.16), value: editorFeedback)
        .onAppear {
            var initial = NoteStore.readText(url: fileURL)
            if initial.isEmpty {
                let anchor = store.config.anchorHeading.trimmingCharacters(in: .whitespacesAndNewlines)
                initial = anchor.isEmpty ? "" : "\(anchor)\n"
            }
            text = initial
            savedSnapshot = initial
        }
    }

    private func showLocalFeedback(_ msg: String, level: FeedbackLevel, detail: String? = nil) {
        let item = FeedbackMessage(level: level, text: msg, detail: detail)
        editorFeedback = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if editorFeedback?.id == item.id {
                editorFeedback = nil
            }
        }
    }
}

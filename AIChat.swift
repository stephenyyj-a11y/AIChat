import SwiftUI
import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Data Model

enum MessageRole: String, Codable {
    case user
    case assistant
    case system
}

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let role: MessageRole
    var content: String
    var imageData: Data?

    static func == (lhs: ChatMessage, rhs: ChatMessage) -> Bool {
        lhs.id == rhs.id && lhs.content == rhs.content
    }
}

// MARK: - Chat Service

class ChatService: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isLoading = false
    @Published var selectedModel = "gpt-5.4"
    @Published var webSearchEnabled = false

    static let availableModels = [
        "gpt-5.4",
        "gpt-4o",
        "gpt-4o-mini",
        "claude-sonnet-4-20250514",
        "claude-opus-4-20250514",
        "deepseek-chat",
        "deepseek-reasoner",
    ]

    private let apiURL = "https://new.aicode.us.com/v1/chat/completions"
    private let apiKey = "sk-j2HRfMCOZIbWfWaN75E10eB84cEf48D09a07559fC07a8fB0"
    private var currentTask: Task<Void, Never>?

    func sendMessage(_ text: String, imageData: Data? = nil) {
        let userMessage = ChatMessage(role: .user, content: text, imageData: imageData)
        messages.append(userMessage)

        let assistantMessage = ChatMessage(role: .assistant, content: "")
        messages.append(assistantMessage)
        isLoading = true

        currentTask?.cancel()
        currentTask = Task {
            await performStream()
        }
    }

    func stopGenerating() {
        currentTask?.cancel()
        currentTask = nil
        isLoading = false
    }

    private func performStream() async {
        guard let url = URL(string: apiURL) else {
            await appendError("Invalid API URL")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let bodyMessages: [[String: Any]] = messages.dropLast().map { msg in
            if let imgData = msg.imageData {
                let base64 = imgData.base64EncodedString()
                let content: [[String: Any]] = [
                    ["type": "text", "text": msg.content.isEmpty ? "Describe this image" : msg.content],
                    ["type": "image_url", "image_url": ["url": "data:image/png;base64,\(base64)"]]
                ]
                return ["role": msg.role.rawValue, "content": content] as [String: Any]
            } else {
                return ["role": msg.role.rawValue, "content": msg.content] as [String: Any]
            }
        }

        var body: [String: Any] = [
            "model": selectedModel,
            "messages": Array(bodyMessages),
            "stream": true
        ]

        if webSearchEnabled {
            body["web_search"] = true
        }

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            await appendError("Failed to encode request: \(error.localizedDescription)")
            return
        }

        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                await appendError("Invalid response")
                return
            }

            guard httpResponse.statusCode == 200 else {
                var errorBody = ""
                for try await line in bytes.lines {
                    errorBody += line
                }
                await appendError("HTTP \(httpResponse.statusCode): \(errorBody)")
                return
            }

            for try await line in bytes.lines {
                if Task.isCancelled { break }

                guard line.hasPrefix("data: ") else { continue }
                let payload = String(line.dropFirst(6))
                if payload == "[DONE]" { break }

                guard let data = payload.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = json["choices"] as? [[String: Any]],
                      let delta = choices.first?["delta"] as? [String: Any],
                      let content = delta["content"] as? String else { continue }

                await MainActor.run {
                    if !self.messages.isEmpty {
                        self.messages[self.messages.count - 1].content += content
                    }
                }
            }
        } catch is CancellationError {
            // cancelled, do nothing
        } catch {
            if !Task.isCancelled {
                await appendError("Network error: \(error.localizedDescription)")
            }
        }

        await MainActor.run {
            self.isLoading = false
            // Remove empty assistant message if no content received
            if let last = self.messages.last, last.role == .assistant && last.content.isEmpty {
                self.messages.removeLast()
            }
        }
    }

    private func appendError(_ text: String) async {
        await MainActor.run {
            if !self.messages.isEmpty && self.messages.last?.role == .assistant {
                self.messages[self.messages.count - 1].content = "⚠️ \(text)"
            }
            self.isLoading = false
        }
    }
}

// MARK: - Message Bubble View

struct MessageBubbleView: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 60) }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                Text(message.role == .user ? "You" : "AI")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                if let imgData = message.imageData, let nsImage = NSImage(data: imgData) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 300, maxHeight: 300)
                        .cornerRadius(10)
                }

                if !message.content.isEmpty {
                    Text(message.content)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(message.role == .user ? Color.blue : Color.gray.opacity(0.2))
                        )
                        .foregroundColor(message.role == .user ? .white : .primary)
                        .textSelection(.enabled)
                }
            }

            if message.role == .assistant { Spacer(minLength: 60) }
        }
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @ObservedObject var chatService: ChatService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Settings")
                .font(.title2)
                .fontWeight(.semibold)

            // Model picker
            VStack(alignment: .leading, spacing: 6) {
                Text("Model")
                    .font(.headline)
                Picker("", selection: $chatService.selectedModel) {
                    ForEach(ChatService.availableModels, id: \.self) { model in
                        Text(model).tag(model)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            // Web search toggle
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Web Search", isOn: $chatService.webSearchEnabled)
                    .font(.headline)
                Text("Enable internet search for up-to-date information")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(24)
        .frame(width: 350, height: 250)
    }
}

// MARK: - Content View

struct ContentView: View {
    @StateObject private var chatService = ChatService()
    @State private var inputText = ""
    @State private var showSettings = false
    @State private var pendingImage: Data?
    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack {
                Text("AI Chat")
                    .font(.headline)
                Spacer()
                if chatService.webSearchEnabled {
                    Image(systemName: "globe")
                        .foregroundColor(.blue)
                        .font(.caption)
                }
                Text(chatService.selectedModel)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            // Chat messages
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(chatService.messages) { message in
                            MessageBubbleView(message: message)
                        }

                        if chatService.isLoading, let last = chatService.messages.last,
                           last.role == .assistant, last.content.isEmpty {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Thinking...")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.leading, 8)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                    }
                    .padding()
                }
                .onChange(of: chatService.messages) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }

            Divider()

            // Image preview
            if let imgData = pendingImage, let nsImage = NSImage(data: imgData) {
                HStack {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 80)
                        .cornerRadius(8)
                    Button(action: { pendingImage = nil }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }

            // Input area
            HStack(spacing: 10) {
                // Attach image button
                Button(action: pickImage) {
                    Image(systemName: "photo")
                }
                .buttonStyle(.plain)
                .help("Attach image")

                TextField("Type a message...", text: $inputText)
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.gray.opacity(0.1))
                    )
                    .focused($isInputFocused)
                    .onSubmit { send() }

                if chatService.isLoading {
                    Button("Stop") {
                        chatService.stopGenerating()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("Send") {
                        send()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingImage == nil)
                    .keyboardShortcut(.return, modifiers: [])
                }
            }
            .padding(12)
        }
        .frame(minWidth: 500, minHeight: 400)
        .onAppear {
            isInputFocused = true
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                // Cmd+V paste image from clipboard
                if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "v" {
                    if let imgData = imageFromClipboard() {
                        pendingImage = imgData
                        return nil // consume the event
                    }
                }
                return event
            }
        }
        .onDrop(of: [UTType.image], isTargeted: nil) { providers in
            if let provider = providers.first {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data = data {
                        DispatchQueue.main.async { pendingImage = data }
                    }
                }
            }
            return true
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(chatService: chatService)
        }
    }

    private func send() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || pendingImage != nil else { return }
        let img = pendingImage
        inputText = ""
        pendingImage = nil
        chatService.sendMessage(text, imageData: img)
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url,
           let data = try? Data(contentsOf: url) {
            pendingImage = data
        }
    }

    private func imageFromClipboard() -> Data? {
        let pb = NSPasteboard.general
        if let data = pb.data(forType: .png) { return data }
        if let data = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: data),
           let png = rep.representation(using: .png, properties: [:]) { return png }
        return nil
    }
}

// MARK: - App Entry

@main
struct AIChatApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 700, height: 800)
    }
}

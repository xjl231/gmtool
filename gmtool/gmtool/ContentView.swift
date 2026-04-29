import SwiftUI
import AppKit

struct ContentView: View {
    @StateObject private var networkManager = NetworkManager()
    @State private var selectedSessionID: UUID?
    
    var body: some View {
        NavigationSplitView {
            List(selection: $selectedSessionID) {
                Section("所有连接") {
                    ForEach(networkManager.sessions) { session in
                        NavigationLink(value: session.id) {
                            HStack {
                                Circle()
                                    .fill(session.isActive ? Color.green : Color.red.opacity(0.7))
                                    .frame(width: 8, height: 8)
                                
                                Text(session.endpoint)
                                    .font(.system(.body, design: .monospaced))
                                    .strikethrough(!session.isActive)
                                    .foregroundColor(session.isActive ? .primary : .secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 300)
            .safeAreaInset(edge: .bottom) {
                Button(action: { networkManager.clearDisconnectedSessions() }) {
                    Label("清理无效连接", systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.small).padding()
            }
            
        } detail: {
            if let session = currentSession {
                SessionDetailView(session: session, networkManager: networkManager)
            } else {
                LogConsoleView(
                    title: "系统日志",
                    richText: networkManager.systemLogs,
                    sessionId: networkManager.systemSessionId,
                    updateTrigger: networkManager.systemUpdateTrigger, // 🌟 传入系统心跳
                    isActive: false,
                    onSend: nil
                )
            }
        }
        .onChange(of: networkManager.sessions.count) {
            if let last = networkManager.sessions.last, selectedSessionID == nil { selectedSessionID = last.id }
        }
        .frame(minWidth: 1000, minHeight: 750)
    }
    
    private var currentSession: ClientSession? {
        networkManager.sessions.first(where: { $0.id == selectedSessionID })
    }
}

struct SessionDetailView: View {
    @ObservedObject var session: ClientSession
    var networkManager: NetworkManager
    
    var body: some View {
        VStack(spacing: 0) {
//            HeaderDashboardView(session: session)
//            Divider()
//            
//            TabView {
//                VStack { Text("基础功能区").foregroundColor(.secondary) }.tabItem { Text("基础功能") }
//                VStack { Text("渲染设置区").foregroundColor(.secondary) }.tabItem { Text("显示设置") }
//            }
//            .frame(height: 180)
//            Divider()
            
            LogConsoleView(
                title: session.endpoint,
                richText: session.richLogs,
                sessionId: session.id,
                updateTrigger: session.updateTrigger, // 🌟 传入客户端心跳
                isActive: session.isActive,
                onSend: { cmd in networkManager.sendCommand(cmd, to: session.id) }
            )
        }
    }
}

//struct HeaderDashboardView: View {
//    @ObservedObject var session: ClientSession
//    
//    var body: some View {
//        HStack(spacing: 15) {
//            VStack(alignment: .leading) {
//                Text(session.endpoint).font(.headline)
//                Text(session.isActive ? "在线" : "已离线")
//                    .font(.caption).foregroundColor(session.isActive ? .green : .secondary)
//            }
//            Spacer()
//            DataCard(title: "FPS", value: session.perfData.fps)
//            DataCard(title: "MEM", value: session.perfData.mem)
//            DataCard(title: "MonoHeap", value: session.perfData.monoHeap)
//            DataCard(title: "DrawCall", value: session.perfData.drawCall)
//        }
//        .padding()
//        .background(Color(NSColor.windowBackgroundColor))
//    }
//}

struct LogConsoleView: View {
    let title: String
    let richText: NSAttributedString
    let sessionId: UUID
    let updateTrigger: Int // 🌟 接收心跳
    let isActive: Bool
    let onSend: ((String) -> Void)?
    
    @State private var text: String = ""
    @State private var isAutoScroll: Bool = true
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.caption).foregroundColor(.secondary)
                Spacer()
                Toggle("自动滚动日志", isOn: $isAutoScroll)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
            .padding(8)
            .background(Color(NSColor.windowBackgroundColor))
            
            Divider()
            
            // 🌟 传入 updateTrigger 强制原生组件刷新
            MacTextView(text: richText, sessionId: sessionId, updateTrigger: updateTrigger, isAutoScroll: $isAutoScroll)
            
//            Divider()
//            
//            if let sendAction = onSend {
//                HStack {
//                    TextField("发送指令...", text: $text)
//                        .textFieldStyle(.roundedBorder)
//                        .onSubmit { submit(action: sendAction) }
//                    Button("发送") { submit(action: sendAction) }
//                }
//                .padding()
//                .disabled(!isActive)
//                .background(Color(NSColor.windowBackgroundColor))
//            }
        }
    }
    
    private func submit(action: (String) -> Void) {
        guard !text.isEmpty else { return }
        action(text)
        text = ""
    }
}

struct MacTextView: NSViewRepresentable {
    var text: NSAttributedString
    var sessionId: UUID
    var updateTrigger: Int // 🌟 SwiftUI 会监听这个 Int，只要它变了就会调用 updateNSView
    @Binding var isAutoScroll: Bool

    func makeCoordinator() -> Coordinator { Coordinator(sessionId: sessionId, lastAutoScroll: isAutoScroll) }
    
    class Coordinator {
        var sessionId: UUID
        var lastAutoScroll: Bool
        init(sessionId: UUID, lastAutoScroll: Bool) {
            self.sessionId = sessionId
            self.lastAutoScroll = lastAutoScroll
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 8, height: 10)
        
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        // 如果切换了不同的客户端，全量重新渲染
        if context.coordinator.sessionId != sessionId {
            context.coordinator.sessionId = sessionId
            textView.textStorage?.setAttributedString(text)
            if isAutoScroll {
                DispatchQueue.main.async { textView.scrollToEndOfDocument(nil) }
            }
            return
        }

        // 🌟 核心刷新逻辑：安全地附加差异文本
        let currentLen = textView.textStorage?.length ?? 0
        if text.length > currentLen {
            let diff = text.attributedSubstring(from: NSRange(location: currentLen, length: text.length - currentLen))
            
            // 安全地操作底层的富文本存储
            textView.textStorage?.beginEditing()
            textView.textStorage?.append(diff)
            textView.textStorage?.endEditing()
            
            // 如果处于自动滚动状态，等待布局完成后安全滚动到底部
            if isAutoScroll {
                DispatchQueue.main.async { textView.scrollToEndOfDocument(nil) }
            }
        } else if text.length < currentLen {
            // 如果触发了底层的清理机制（日志超过限度被裁剪），全量覆盖对齐
            textView.textStorage?.setAttributedString(text)
            if isAutoScroll {
                DispatchQueue.main.async { textView.scrollToEndOfDocument(nil) }
            }
        }
        
        // 处理用户手动开关
        if isAutoScroll && !context.coordinator.lastAutoScroll {
            DispatchQueue.main.async { textView.scrollToEndOfDocument(nil) }
        }
        context.coordinator.lastAutoScroll = isAutoScroll
    }
}

struct DataCard: View {
    var title: String; var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary)
            Text(value).font(.system(.body, design: .monospaced)).fontWeight(.bold)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(minWidth: 90)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(5)
    }
}

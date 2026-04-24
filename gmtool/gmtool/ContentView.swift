import SwiftUI

struct ContentView: View {
    @StateObject private var networkManager = NetworkManager()
    @State private var selectedSessionID: UUID?
    @State private var commandText: String = ""
    
    var body: some View {
        NavigationSplitView {
            // 左侧：列表
            List(selection: $selectedSessionID) {
                Section("所有连接") {
                    ForEach(networkManager.sessions) { session in
                        NavigationLink(value: session.id) {
                            HStack {
                                // 🌟 优化：断开显示红色/灰色
                                Circle()
                                    .fill(session.isActive ? Color.green : Color.red.opacity(0.7))
                                    .frame(width: 8, height: 8)
                                
                                Text(session.endpoint)
                                    .font(.system(.body, design: .monospaced))
                                    .strikethrough(!session.isActive) // 离线时加删除线（可选）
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
                    Label("清理无效连接", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.small).padding()
            }
            
        } detail: {
            // 🌟 优化：详情页始终包含看板结构
            VStack(spacing: 0) {
                // 顶部卡片区
                HeaderDashboardView(session: currentSession)
                
                Divider()
                
                // 功能控制区
                TabView {
                    VStack { Text("基础功能区").foregroundColor(.secondary) }.tabItem { Text("基础功能") }
                    VStack { Text("渲染设置区").foregroundColor(.secondary) }.tabItem { Text("显示设置") }
                }
                .frame(height: 180)
                
                Divider()
                
                // 日志区
                LogConsoleView(
                    title: currentSession?.endpoint ?? "系统日志",
                    logs: currentSession?.logs ?? networkManager.systemLogs,
                    isActive: currentSession?.isActive ?? false,
                    onSend: { cmd in
                        networkManager.sendCommand(cmd, to: selectedSessionID)
                    }
                )
            }
        }
        // 🌟 优化：当新客户端连接时，自动选择它
        .onChange(of: networkManager.sessions.count) {
            if let last = networkManager.sessions.last, selectedSessionID == nil {
                selectedSessionID = last.id
            }
        }
        .frame(minWidth: 1000, minHeight: 750)
    }
    
    private var currentSession: ClientSession? {
        networkManager.sessions.first(where: { $0.id == selectedSessionID })
    }
}

// 顶部性能看板
struct HeaderDashboardView: View {
    var session: ClientSession?
    
    var body: some View {
        HStack(spacing: 15) {
            VStack(alignment: .leading) {
                Text(session?.endpoint ?? "未选择客户端").font(.headline)
                Text(session?.isActive == true ? "在线" : (session == nil ? "就绪" : "已离线"))
                    .font(.caption).foregroundColor(session?.isActive == true ? .green : .secondary)
            }
            Spacer()
            // 🌟 即使未连接也显示的卡片
            DataCard(title: "FPS", value: session?.fps ?? "0")
            DataCard(title: "MEM", value: session?.mem ?? "0 MB")
            DataCard(title: "MonoHeap", value: session?.monoHeap ?? "0 MB")
            DataCard(title: "DrawCall", value: session?.drawCall ?? "0")
        }
        .padding()
        .background(Color(NSColor.windowBackgroundColor))
    }
}

// 日志控制台组件
struct LogConsoleView: View {
    let title: String
    let logs: [LogItem]
    let isActive: Bool
    let onSend: (String) -> Void
    @State private var text: String = ""
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).padding(8).foregroundColor(.secondary)
            
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(logs) { log in
                            Text(log.text)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                                .id(log.id)
                        }
                    }
                    .padding(.horizontal)
                }
                .onChange(of: logs.count) {
                    if let last = logs.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .background(Color(NSColor.textBackgroundColor))
            
            HStack {
                TextField("发送指令...", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }
                Button("发送") { submit() }
            }
            .padding()
            .disabled(!isActive && title != "系统日志")
            .background(Color(NSColor.windowBackgroundColor))
        }
    }
    
    private func submit() {
        guard !text.isEmpty else { return }
        onSend(text)
        text = ""
    }
}

// DataCard 样式保持一致
struct DataCard: View {
    var title: String
    var value: String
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

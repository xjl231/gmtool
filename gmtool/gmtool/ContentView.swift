import SwiftUI

struct ContentView: View {
    @StateObject private var networkManager = NetworkManager()
    @State private var selectedSessionID: UUID?
    @State private var commandText: String = ""
    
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
            VStack(spacing: 0) {
//                HeaderDashboardView(session: currentSession)
//                Divider()
//                
////                TabView {
////                    VStack { Text("基础功能区").foregroundColor(.secondary) }.tabItem { Text("基础功能") }
////                    VStack { Text("渲染设置区").foregroundColor(.secondary) }.tabItem { Text("显示设置") }
////                }
//                .frame(height: 180)
//                Divider()
//                
                LogConsoleView(
                    title: currentSession?.endpoint ?? "系统日志",
                    logs: currentSession?.logs ?? networkManager.systemLogs,
                    isActive: currentSession?.isActive ?? false,
                    onSend: { cmd in networkManager.sendCommand(cmd, to: selectedSessionID) }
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
            DataCard(title: "FPS", value: session?.perfData.fps ?? "0")
            DataCard(title: "MEM", value: session?.perfData.mem ?? "0 MB")
            DataCard(title: "MonoHeap", value: session?.perfData.monoHeap ?? "0 MB")
            DataCard(title: "DrawCall", value: session?.perfData.drawCall ?? "0")
        }
        .padding()
        .background(Color(NSColor.windowBackgroundColor))
    }
}

// 🌟 终极版：富文本单例渲染 + 完美拖拽选择 + 滚锁
struct LogConsoleView: View {
    let title: String
    let logs: [LogItem]
    let isActive: Bool
    let onSend: (String) -> Void
    
    @State private var text: String = ""
    @State private var isAutoScroll: Bool = true
    
    // 🌟 核心魔法：将所有离散的日志转化为一整篇“带有不同颜色”的文章
    private var combinedLogs: AttributedString {
        var result = AttributedString()
        for log in logs {
            var line = AttributedString(log.text + "\n")
            line.foregroundColor = log.level.color
            result.append(line)
        }
        return result
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            
            // 顶部栏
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
            
            ScrollViewReader { proxy in
                ScrollView {
                    // 🌟 抛弃 LazyVStack！直接渲染合成的整篇文章
                    Text(combinedLogs)
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.bottom, 10)
                        .textSelection(.enabled) // 💡 彻底激活 Cmd+A 和跨行拖动！
                    
                    // 🌟 一个隐形的锚点，永远呆在最底部，专治各种滚动不服
                    Spacer()
                        .frame(height: 1)
                        .id("BOTTOM_ANCHOR")
                }
                // 当日志新增时触发
                .onChange(of: logs.count) {
                    if isAutoScroll { proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom) }
                }
                // 当用户手动打开开关时，立刻滚到底部
                .onChange(of: isAutoScroll) {
                    if isAutoScroll { proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom) }
                }
            }
            .background(Color(NSColor.textBackgroundColor))
            
//            Divider()
//            
//            HStack {
//                TextField("发送指令...", text: $text)
//                    .textFieldStyle(.roundedBorder)
//                    .onSubmit { submit() }
//                Button("发送") { submit() }
//            }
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

// DataCard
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

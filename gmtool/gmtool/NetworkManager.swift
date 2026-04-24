import Foundation
import Network
import Combine

struct LogItem: Identifiable, Hashable {
    let id = UUID()
    let text: String
}

struct ClientSession: Identifiable, Hashable {
    let id: UUID = UUID()
    let endpoint: String
    var isActive: Bool = true
    var logs: [LogItem] = []
    
    // 预留性能数据字段
    var fps: String = "0"
    var mem: String = "0 MB"
    var monoHeap: String = "0 MB"
    var drawCall: String = "0"
    
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: ClientSession, rhs: ClientSession) -> Bool { lhs.id == rhs.id }
}

class NetworkManager: ObservableObject {
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private let queue = DispatchQueue(label: "GMTool.TCPServerQueue")
    
    @Published var isListening: Bool = false
    @Published var sessions: [ClientSession] = []
    @Published var systemLogs: [LogItem] = []
    
    init() { startListening(on: 37403) }
    
    func startListening(on port: UInt16) {
        do {
            let nwPort = NWEndpoint.Port(integerLiteral: port)
            listener = try NWListener(using: .tcp, on: nwPort)
            listener?.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    self?.isListening = (state == .ready)
                    if state == .ready { self?.appendSystemLog("🚀 服务端就绪：监听端口 \(port)") }
                }
            }
            listener?.newConnectionHandler = { [weak self] conn in self?.handleNewConnection(conn) }
            listener?.start(queue: queue)
        } catch { appendSystemLog("❌ 监听失败: \(error)") }
    }
    
    private func handleNewConnection(_ connection: NWConnection) {
        let endpointString = "\(connection.endpoint)"
        let newSession = ClientSession(endpoint: endpointString)
        
        DispatchQueue.main.async {
            self.sessions.append(newSession)
            self.connections[newSession.id] = connection
            self.appendSystemLog("👋 客户端接入: \(endpointString)")
        }
        
        connection.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.updateSessionStatus(id: newSession.id, active: true)
                    self?.receiveData(for: newSession.id)
                case .failed, .cancelled:
                    // 🌟 优化：明确更新为不活跃状态
                    self?.updateSessionStatus(id: newSession.id, active: false)
                    self?.connections.removeValue(forKey: newSession.id)
                default: break
                }
            }
        }
        connection.start(queue: queue)
    }
    
    private func updateSessionStatus(id: UUID, active: Bool) {
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            sessions[index].isActive = active
        }
    }
    
    func clearDisconnectedSessions() {
        sessions.removeAll { !$0.isActive }
    }
    
    private func appendSystemLog(_ log: String) {
        let timeString = Date().formatted(date: .omitted, time: .standard)
        systemLogs.append(LogItem(text: "[\(timeString)] \(log)"))
    }
    
    private func appendClientLog(id: UUID, message: String) {
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            let timeString = Date().formatted(date: .omitted, time: .standard)
            sessions[index].logs.append(LogItem(text: "[\(timeString)] \(message)"))
        }
    }
    
    private func receiveData(for id: UUID) {
        guard let connection = connections[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            if let data = data, !data.isEmpty {
                let msg = String(data: data, encoding: .utf8) ?? "Binary (\(data.count) bytes)"
                DispatchQueue.main.async { self?.appendClientLog(id: id, message: "🔽 \(msg)") }
            }
            if isComplete { connection.cancel() }
            else if error == nil { self?.receiveData(for: id) }
        }
    }
    
    func sendCommand(_ command: String, to id: UUID? = nil) {
        guard let data = command.data(using: .utf8) else { return }
        if let targetId = id { connections[targetId]?.send(content: data, completion: .contentProcessed({ _ in })) }
        else { for conn in connections.values { conn.send(content: data, completion: .contentProcessed({ _ in })) } }
    }
}

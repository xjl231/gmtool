import Foundation
import Network
import Combine
import SwiftUI

enum LogLevel {
    case normal, warning, error, success, system
    
    var color: Color {
        switch self {
        case .warning: return .yellow
        case .error: return .red
        case .success: return .green
        case .system: return .secondary
        case .normal: return .primary
        }
    }
}

struct PerformanceData {
    var fps: String = "0"
    var mem: String = "0 MB"
    var monoHeap: String = "0 MB"
    var drawCall: String = "0"
}

struct LogItem: Identifiable, Hashable {
    let id = UUID()
    let text: String
    let level: LogLevel
}

struct ClientSession: Identifiable, Hashable {
    var id: UUID = UUID()
    let endpoint: String
    var isActive: Bool = true
    var logs: [LogItem] = []
    var perfData: PerformanceData = PerformanceData()
    
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: ClientSession, rhs: ClientSession) -> Bool { lhs.id == rhs.id }
}

class NetworkManager: ObservableObject {
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var buffers: [UUID: Data] = [:]
    private let queue = DispatchQueue(label: "GMTool.TCPServerQueue")
    
    private let maxLogLimit = 1500 // 依然保留1500条上限保护内存
    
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
                    switch state {
                    case .ready:
                        self?.isListening = true
                        self?.appendSystemLog("🚀 服务端就绪：监听端口 \(port)", level: .success)
                    case .failed(let error):
                        self?.isListening = false
                        self?.appendSystemLog("❌ 监听失败: \(error.localizedDescription)", level: .error)
                    case .cancelled:
                        self?.isListening = false
                    default: break
                    }
                }
            }
            listener?.newConnectionHandler = { [weak self] conn in self?.handleNewConnection(conn) }
            listener?.start(queue: queue)
        } catch {
            appendSystemLog("❌ 初始化监听异常: \(error.localizedDescription)", level: .error)
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        let id = UUID()
        let endpointString = "\(connection.endpoint)"
        DispatchQueue.main.async {
            self.sessions.append(ClientSession(id: id, endpoint: endpointString))
            self.connections[id] = connection
            self.buffers[id] = Data()
            self.appendSystemLog("👋 客户端接入: \(endpointString)", level: .success)
        }
        
        connection.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.updateSessionStatus(id: id, active: true)
                    self?.receiveData(for: id)
                case .failed(_), .cancelled:
                    self?.updateSessionStatus(id: id, active: false)
                    self?.connections.removeValue(forKey: id)
                    self?.appendSystemLog("🔌 客户端断开: \(endpointString)", level: .system)
                default: break
                }
            }
        }
        connection.start(queue: queue)
    }

    private func receiveData(for id: UUID) {
        guard let connection = connections[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            if let data = data, !data.isEmpty {
                self?.processIncomingData(id: id, newData: data)
            }
            if isComplete { connection.cancel() }
            else if error == nil { self?.receiveData(for: id) }
        }
    }

    private func processIncomingData(id: UUID, newData: Data) {
        buffers[id]?.append(newData)
        guard let buffer = buffers[id] else { return }
        let text = String(decoding: buffer, as: UTF8.self)
        if extractAndHandle(id: id, text: text) { buffers[id]?.removeAll() }
    }

    private func extractAndHandle(id: UUID, text: String) -> Bool {
        let chunks = text.components(separatedBy: "{\"event\":")
        var hasProcessedAnyJSON = false

        for chunk in chunks.dropFirst() {
            let potentialJSON = "{\"event\":" + chunk
            
            if let validJSONString = extractValidJSON(from: potentialJSON),
               let jsonData = validJSONString.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: jsonData, options: []) as? [String: Any] {

                hasProcessedAnyJSON = true

                if let event = dict["event"] as? String {
                    if event == "log", let logText = dict["text"] as? String {
                        
                        var logLevel: LogLevel = .normal
                        let lowerText = logText.lowercased()
                        if lowerText.contains("connect") || lowerText.contains("GameApp") { logLevel = .success}
                        if let type = dict["type"] as? String {
                            let lowerType = type.lowercased()
                            if lowerType.contains("warning") { logLevel = .warning }
                            else if lowerType.contains("error") || lowerType.contains("exception") || lowerType.contains("fail") { logLevel = .error }
//                            else if lowerType.contains("connect") || lowerType.contains("GameApp") { logLevel = .success}
                        }
                        
                        
                        DispatchQueue.main.async { self.appendClientLog(id: id, message: logText, level: logLevel) }
                    } else if event == "stats" {
                        DispatchQueue.main.async { self.updatePerformance(id: id, text: validJSONString) }
                    }
                }
            }
        }

        if !hasProcessedAnyJSON {
            var plainText = text.components(separatedBy: .controlCharacters.subtracting(.newlines)).joined()
            plainText = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            
            if !plainText.isEmpty {
                let lower = plainText.lowercased()
                let isPerf = lower.contains("fps") && (lower.contains("mem") || lower.contains("mono") || lower.contains("drawcall"))
                
                DispatchQueue.main.async {
                    if isPerf { self.updatePerformance(id: id, text: plainText); hasProcessedAnyJSON = true }
                }
            }
        }
        return hasProcessedAnyJSON
    }

    private func extractValidJSON(from string: String) -> String? {
        var braceCount = 0; var inString = false; var escapeNext = false
        for (i, char) in string.enumerated() {
            if escapeNext { escapeNext = false; continue }
            if char == "\\" { escapeNext = true; continue }
            if char == "\"" { inString.toggle(); continue }
            if !inString {
                if char == "{" { braceCount += 1 }
                else if char == "}" {
                    braceCount -= 1
                    if braceCount == 0 { return String(string[...string.index(string.startIndex, offsetBy: i)]) }
                }
            }
        }
        return nil
    }

    private func updatePerformance(id: UUID, text: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let fps = extractMetric(text, keyword: "fps"); if !fps.isEmpty { sessions[index].perfData.fps = fps }
        let mem = extractMetric(text, keyword: "mem"); if !mem.isEmpty { sessions[index].perfData.mem = mem + " MB" }
        let mono = extractMetric(text, keyword: "mono"); if !mono.isEmpty { sessions[index].perfData.monoHeap = mono + " MB" }
        let drawcall = extractMetric(text, keyword: "drawcall"); if !drawcall.isEmpty { sessions[index].perfData.drawCall = drawcall }
    }
    
    private func extractMetric(_ text: String, keyword: String) -> String {
        let pattern = "(?i)\(keyword)[^0-9\\.]*([0-9]+(?:\\.[0-9]+)?)"
        if let regex = try? NSRegularExpression(pattern: pattern, options: []),
           let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)) {
            if let range = Range(match.range(at: 1), in: text) { return String(text[range]) }
        }
        return ""
    }

    private func updateSessionStatus(id: UUID, active: Bool) {
        if let index = sessions.firstIndex(where: { $0.id == id }) { sessions[index].isActive = active }
    }

    private func appendClientLog(id: UUID, message: String, level: LogLevel = .normal) {
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            let dateFormatter = DateFormatter(); dateFormatter.dateFormat = "yyyy-MM-dd "
            var finalMessage = message
            if message.hasPrefix("[") {
                finalMessage.insert(contentsOf: dateFormatter.string(from: Date()), at: finalMessage.index(after: finalMessage.startIndex))
            } else {
                let tf = DateFormatter(); tf.dateFormat = "yyyy-MM-dd HH:mm:ss"
                finalMessage = "[\(tf.string(from: Date()))] \(message)"
            }
            
            sessions[index].logs.append(LogItem(text: finalMessage, level: level))
            if sessions[index].logs.count > maxLogLimit { sessions[index].logs.removeFirst(500) }
        }
    }

    private func appendSystemLog(_ log: String, level: LogLevel = .system) {
        let tf = DateFormatter(); tf.dateFormat = "yyyy-MM-dd HH:mm:ss"
        systemLogs.append(LogItem(text: "[\(tf.string(from: Date()))] \(log)", level: level))
        if systemLogs.count > maxLogLimit { systemLogs.removeFirst(500) }
    }
    
    func clearDisconnectedSessions() { sessions.removeAll { !$0.isActive } }
    
    func sendCommand(_ command: String, to id: UUID? = nil) {
        guard let data = command.data(using: .utf8) else { return }
        if let targetId = id { connections[targetId]?.send(content: data, completion: .contentProcessed({ _ in })) }
        else { for conn in connections.values { conn.send(content: data, completion: .contentProcessed({ _ in })) } }
    }
}

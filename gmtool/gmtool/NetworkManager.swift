import Foundation
import Network
import Combine
import SwiftUI

enum LogLevel {
    case normal, warning, error, success, system
    
    var color: NSColor {
        switch self {
        case .warning: return .systemYellow
        case .error: return .systemRed
        case .success: return .systemGreen
        case .system: return .secondaryLabelColor
        case .normal: return .textColor
        }
    }
}

struct PerformanceData {
    var fps: String = "0"
    var mem: String = "0 MB"
    var monoHeap: String = "0 MB"
    var drawCall: String = "0"
}

class ClientSession: Identifiable, ObservableObject, Hashable {
    let id: UUID = UUID()
    let endpoint: String
    
    @Published var isActive: Bool = true
    @Published var perfData: PerformanceData = PerformanceData()
    
    // 🌟 核心修复：心跳触发器。每次数值变动，强制刷新UI
    @Published var updateTrigger: Int = 0
    
    var richLogs = NSMutableAttributedString()
    
    init(endpoint: String) { self.endpoint = endpoint }
    
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: ClientSession, rhs: ClientSession) -> Bool { lhs.id == rhs.id }
    
    func appendLog(message: String, level: LogLevel) {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd "
        
        var finalMessage = message
        if message.hasPrefix("[") {
            finalMessage.insert(contentsOf: dateFormatter.string(from: Date()), at: finalMessage.index(after: finalMessage.startIndex))
        } else {
            let tf = DateFormatter(); tf.dateFormat = "yyyy-MM-dd HH:mm:ss"
            finalMessage = "[\(tf.string(from: Date()))] \(message)"
        }
        
        let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: level.color, .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]
        let attrStr = NSAttributedString(string: finalMessage + "\n", attributes: attrs)
        
        DispatchQueue.main.async {
            self.richLogs.append(attrStr)
            if self.richLogs.length > 200_000 { self.richLogs.deleteCharacters(in: NSRange(location: 0, length: 50_000)) }
            
            // 🌟 增加心跳，强制 SwiftUI 重绘组件
            self.updateTrigger += 1
        }
    }
}

class NetworkManager: ObservableObject {
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var buffers: [UUID: Data] = [:]
    private let queue = DispatchQueue(label: "GMTool.TCPServerQueue")
    
    @Published var isListening: Bool = false
    @Published var sessions: [ClientSession] = []
    
    // 🌟 系统日志的心跳触发器
    @Published var systemUpdateTrigger: Int = 0
    var systemLogs = NSMutableAttributedString()
    let systemSessionId = UUID()
    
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
        } catch { appendSystemLog("❌ 初始化监听异常: \(error.localizedDescription)", level: .error) }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        let endpointString = "\(connection.endpoint)"
        let newSession = ClientSession(endpoint: endpointString)
        let id = newSession.id
        
        DispatchQueue.main.async {
            self.sessions.append(newSession)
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
            if let data = data, !data.isEmpty { self?.processIncomingData(id: id, newData: data) }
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
                        }
                        if let session = sessions.first(where: { $0.id == id }) { session.appendLog(message: logText, level: logLevel) }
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
                if isPerf {
                    DispatchQueue.main.async { self.updatePerformance(id: id, text: plainText) }
                    hasProcessedAnyJSON = true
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
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        let fps = extractMetric(text, keyword: "fps"); if !fps.isEmpty { session.perfData.fps = fps }
        let mem = extractMetric(text, keyword: "mem"); if !mem.isEmpty { session.perfData.mem = mem + " MB" }
        let mono = extractMetric(text, keyword: "mono"); if !mono.isEmpty { session.perfData.monoHeap = mono + " MB" }
        let drawcall = extractMetric(text, keyword: "drawcall"); if !drawcall.isEmpty { session.perfData.drawCall = drawcall }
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
        if let session = sessions.first(where: { $0.id == id }) {
            DispatchQueue.main.async { session.isActive = active }
        }
    }

    private func appendSystemLog(_ log: String, level: LogLevel = .system) {
        let tf = DateFormatter(); tf.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: level.color, .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]
        let attrStr = NSAttributedString(string: "[\(tf.string(from: Date()))] \(log)\n", attributes: attrs)
        
        DispatchQueue.main.async {
            self.systemLogs.append(attrStr)
            if self.systemLogs.length > 200_000 { self.systemLogs.deleteCharacters(in: NSRange(location: 0, length: 50_000)) }
            
            // 🌟 增加心跳，强制重绘
            self.systemUpdateTrigger += 1
        }
    }
    
    func clearDisconnectedSessions() { sessions.removeAll { !$0.isActive } }
    
    func sendCommand(_ command: String, to id: UUID? = nil) {
        guard let data = command.data(using: .utf8) else { return }
        if let targetId = id { connections[targetId]?.send(content: data, completion: .contentProcessed({ _ in })) }
        else { for conn in connections.values { conn.send(content: data, completion: .contentProcessed({ _ in })) } }
    }
}

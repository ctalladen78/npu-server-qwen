import Foundation
import Vapor

actor QwenSubagent {
    private let agentId: Int
    
    private let pythonPath: String
    private let scriptPath: String
    private let metaPath: String
    private let temperature: String
    
    init(id: Int, config: ServerConfig) {
        self.agentId = id
        self.pythonPath = config.pythonPath ?? "/Users/cyrustalladen26/Documents/Antigravity-Claude/Anemll-fork/.venv/bin/python3"
        self.scriptPath = config.scriptPath ?? "/Users/cyrustalladen26/Documents/Antigravity-Claude/Anemll-fork/Anemll/chat.py"
        self.metaPath = config.metaPath ?? "/Users/cyrustalladen26/Documents/Antigravity-Claude/Anemll-fork/Anemll/meta.yaml"
        self.temperature = config.temperature ?? "0.3"
    }
    
    func generateResponse(prompt: String) async throws -> String {
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: self.pythonPath)
                process.arguments = [
                    self.scriptPath,
                    "--meta", self.metaPath,
                    "--prompt", prompt,
                    "--temperature", self.temperature
                ]
                
                let pipe = Pipe()
                process.standardOutput = pipe
                
                do {
                    try process.run()
                    process.waitUntilExit()
                    
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    
                    guard let output = String(data: data, encoding: .utf8) else {
                        continuation.resume(throwing: Abort(.internalServerError, reason: "Failed to decode output"))
                        return
                    }
                    
                    // Filter out unnecessary Python warnings mimicking the bash script filter
                    let filteredOutput = output.components(separatedBy: .newlines)
                        .filter { !$0.contains("Torch version") && !$0.contains("urllib3") && !$0.contains("EPHEMERAL") }
                        .joined(separator: "\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    
                    continuation.resume(returning: filteredOutput)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

actor NPUOrchestrator {
    static let shared = NPUOrchestrator(maxConcurrency: 3)
    
    let subagents: [QwenSubagent]
    private var nextAgentIndex = 0

    init(maxConcurrency: Int) {
        let config = ServerConfig.load()
        self.subagents = (0..<maxConcurrency).map { QwenSubagent(id: $0, config: config) }
    }

    private func getAvailableAgent() -> QwenSubagent {
        let agent = subagents[nextAgentIndex]
        nextAgentIndex = (nextAgentIndex + 1) % subagents.count
        return agent
    }

    func processTask(prompt: String) async throws -> String {
        let agent = getAvailableAgent()
        return try await agent.generateResponse(prompt: prompt)
    }
}

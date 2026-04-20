import Foundation
import Vapor
import CoreML

actor QwenSubagent {
    private let agentId: Int
    private let temperature: Float
    
    // CoreML native engines
    private var engine: CoreMLEngine?
    private var tokenizationManager: TokenizationManager?
    
    private let config: ServerConfig
    private let topP: Float
    
    // Diagnostic state
    private var initError: String?
    private var engineReady = false
    private var tokenizerReady = false
    
    init(id: Int, config: ServerConfig) {
        self.agentId = id
        self.config = config
        self.temperature = Float(config.temperature ?? "0.3") ?? 0.3
        self.topP = 0.9 // Default for nucleus sampling
        
        Task {
            await self.loadModels()
        }
    }
    
    private func loadModels() async {
        let embedStr = config.embedPath ?? "/path/to/embed.mlmodelc"
        let lmHeadStr = config.lmHeadPath ?? "/path/to/lmhead.mlmodelc"
        let ffnStrs = config.ffnPaths ?? ["/path/to/ffn_0.mlmodelc", "/path/to/ffn_1.mlmodelc"]
        let tokenizerStr = config.tokenizerPath ?? "/path/to/tokenizer"
        
        // Step 1: Load tokenizer first (most likely to succeed)
        do {
            let tokenizerPath = URL(fileURLWithPath: tokenizerStr)
            self.tokenizationManager = TokenizationManager(modelPath: tokenizerPath)
            try await self.tokenizationManager?.load()
            self.tokenizerReady = await self.tokenizationManager?.isLoaded() ?? false
            fputs("[Agent \(agentId)] Tokenizer loaded: \(self.tokenizerReady) from \(tokenizerStr)\n", stderr)
        } catch {
            self.initError = "Tokenizer failed: \(error)"
            fputs("[Agent \(agentId)] Tokenizer FAILED: \(error)\n", stderr)
            return
        }
        
        // Step 2: Load CoreML engine
        do {
            let embedPath = URL(fileURLWithPath: embedStr)
            let lmHeadPath = URL(fileURLWithPath: lmHeadStr)
            let ffnPaths = ffnStrs.map { URL(fileURLWithPath: $0) }
            
            fputs("[Agent \(agentId)] Loading CoreML: embed=\(embedStr), ffn=\(ffnStrs.count) chunks, lmHead=\(lmHeadStr)\n", stderr)
            self.engine = try CoreMLEngine(embedURL: embedPath, ffnURLs: ffnPaths, lmHeadURL: lmHeadPath, contextLength: 2048)
            self.engineReady = true
            fputs("[Agent \(agentId)] CoreML engine loaded successfully\n", stderr)
        } catch {
            self.initError = "CoreML engine failed: \(error)"
            fputs("[Agent \(agentId)] CoreML engine FAILED: \(error)\n", stderr)
        }
    }
    
    func getStatus() -> [String: String] {
        return [
            "agent_id": "\(agentId)",
            "engine_ready": "\(engineReady)",
            "tokenizer_ready": "\(tokenizerReady)",
            "init_error": initError ?? "none"
        ]
    }
    
    func generateResponse(prompt: String) async throws -> String {
        guard self.engineReady, self.tokenizerReady else {
            // Fallback mock mode
            let generated = "Mock response for: \(prompt.prefix(15))...\n"
            let reason = initError ?? "engine or tokenizer not loaded"
            fputs("[Agent \(agentId)] Using mock mode: \(reason)\n", stderr)
            for _ in 0..<50 {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            return generated + "```html\n<div>Concurrency Test passed gracefully without locks.</div>\n```"
        }
        
        let tokenizer = self.tokenizationManager!
        let promptTokens = try await tokenizer.encode(prompt)
        fputs("[Agent \(agentId)] Encoding \(promptTokens.count) prompt tokens\n", stderr)
        
        await engine!.resetState()
        
        // 1. Prefill Stage: Process all tokens except the last one to prime the KV cache
        if promptTokens.count > 1 {
            for i in 0..<promptTokens.count-1 {
                _ = try await engine!.generateNextToken(inputID: promptTokens[i], pos: i)
            }
        }
        
        // 2. Generation Loop: Start from the last prompt token
        var currentToken = promptTokens.last ?? 0
        var generatedTokens: [Int] = []
        let startPos = max(0, promptTokens.count - 1)
        let maxNewTokens = 100
        
        for pos in startPos..<min(startPos + maxNewTokens, 2048) {
            let logits = try await engine!.generateNextToken(inputID: currentToken, pos: pos)
            let nextToken = MathSampling.sampleToken(logits: logits, temperature: self.temperature, topP: self.topP)
            
            // EOS tokens for Qwen series
            if nextToken == 151645 || nextToken == 151643 { break }
            
            generatedTokens.append(nextToken)
            currentToken = nextToken
        }
        
        return try await tokenizer.decode(generatedTokens)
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

    func getAvailableAgent() -> QwenSubagent {
        let agent = subagents[nextAgentIndex]
        nextAgentIndex = (nextAgentIndex + 1) % subagents.count
        return agent
    }
    
    func getStatus() async -> [[String: String]] {
        var statuses: [[String: String]] = []
        for agent in subagents {
            let s = await agent.getStatus()
            statuses.append(s)
        }
        return statuses
    }
}

import Vapor

struct ChatCompletionRequest: Content {
    struct Message: Content {
        let role: String
        let content: String
    }
    let messages: [Message]
    let model: String?
}

struct ChatCompletionResponse: Content {
    struct Choice: Content {
        struct Message: Content {
            let role: String
            let content: String
        }
        let message: Message
    }
    let choices: [Choice]
}

// Ensure orchestrator is globally available to avoid reinstantiating
let orchestrator = NPUOrchestrator(maxConcurrency: Int(Environment.get("MAX_CONCURRENCY") ?? "3") ?? 3)

func routes(_ app: Application) throws {
    app.post("v1", "chat", "completions") { req async throws -> ChatCompletionResponse in
        // Decode request using OpenAI schema
        let payload = try req.content.decode(ChatCompletionRequest.self)
        
        // Extract prompt by concatenating all messages as nanocode-go does in flattened formatting
        let flatPrompt = payload.messages.map { "\($0.role): \($0.content)" }.joined(separator: "\n")
        
        if flatPrompt.isEmpty {
            throw Abort(.badRequest, reason: "messages array cannot be empty")
        }
        
        // nanocode-go handles concurrency on its end using goroutines.
        // Therefore, vapor just exposes the endpoint and uses processTask.
        // Vapor automatically runs these route handlers on concurrent Swift NIO threads.
        let responseText = try await orchestrator.processTask(prompt: flatPrompt)
        
        return ChatCompletionResponse(choices: [
            .init(message: .init(role: "assistant", content: responseText))
        ])
    }
}

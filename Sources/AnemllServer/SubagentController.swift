import Vapor

struct ChatCompletionRequest: Content {
    struct Message: Content {
        var role: String
        var content: String
    }
    var messages: [Message]
    var max_tokens: Int?
    var temperature: Double?
}

struct ChatCompletionResponse: Content {
    struct Choice: Content {
        struct Message: Content {
            var role: String
            var content: String
        }
        var message: Message
        var finish_reason: String
    }
    var id: String
    var choices: [Choice]
}

func subagentRoutes(_ app: Application) throws {
    app.post("v1", "chat", "completions") { req async throws -> ChatCompletionResponse in
        let completionRequest = try req.content.decode(ChatCompletionRequest.self)
        
        let prompt = completionRequest.messages.map { "\($0.role): \($0.content)" }.joined(separator: "\n")
        
        if prompt.isEmpty {
            throw Abort(.badRequest, reason: "messages array cannot be empty")
        }
        
        // Get available agent from Orchestrator
        let agent = await NPUOrchestrator.shared.getAvailableAgent()
        
        // Call agent directly to allow parallel execution across Vapor threads
        let responseText = try await agent.generateResponse(prompt: prompt)
        
        return ChatCompletionResponse(
            id: UUID().uuidString,
            choices: [
                .init(message: .init(role: "assistant", content: responseText), finish_reason: "stop")
            ]
        )
    }
    
    app.get("status") { req async throws -> Response in
        let statuses = await NPUOrchestrator.shared.getStatus()
        let data = try JSONSerialization.data(withJSONObject: statuses, options: .prettyPrinted)
        return Response(status: .ok, headers: ["Content-Type": "application/json"], body: .init(data: data))
    }
}

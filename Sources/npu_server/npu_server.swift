import Vapor

@main
struct NPUServer {
    static func main() async throws {
        let app = try await Application.make()
        
        // Load configuration
        let config = ServerConfig.load()
        
        // Configuration
        app.http.server.configuration.port = config.port ?? 8080
        
        // Increase body size limit if sending large prompts
        app.routes.defaultMaxBodySize = "10mb"
        
        try routes(app)
        
        try await app.execute()
    }
}

func routes(_ app: Application) throws {
    app.get("hello") { req -> String in
        return "Anemll NPU Server V3 is running!"
    }
    
    // Register OpenAI-compatible chat completion routes
    try subagentRoutes(app)
}

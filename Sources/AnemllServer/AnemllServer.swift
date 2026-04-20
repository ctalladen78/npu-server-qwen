import Vapor

@main
struct AnemllServer {
    static func main() async throws {
        let app = try await Application.make()
        
        // Load configuration
        let config = ServerConfig.load()
        
        // Configuration
        app.http.server.configuration.port = config.port ?? 8080
        
        try routes(app)
        
        try await app.execute()
    }
}

func routes(_ app: Application) throws {
    app.get("hello") { req -> String in
        return "Anemll NPU Server is running!"
    }
    
    // Register complex routes
    try subagentRoutes(app)
}

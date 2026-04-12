import Vapor

public func configure(_ app: Application) throws {
    // Increase body size limit if sending large prompts
    app.routes.defaultMaxBodySize = "10mb"

    // Register routes
    try routes(app)
}

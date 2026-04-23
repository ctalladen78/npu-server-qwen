import Foundation
import Vapor
import Yams

struct ServerConfig: Codable {
    var port: Int?
    var pythonPath: String?
    var scriptPath: String?
    var metaPath: String?
    var temperature: String?
    
    static func load() -> ServerConfig {
        let fileManager = FileManager.default
        let currentPath = fileManager.currentDirectoryPath
        let configURL = URL(fileURLWithPath: currentPath).appendingPathComponent("config.yaml")
        
        var config = ServerConfig()
        
        if let data = try? Data(contentsOf: configURL),
           let fileConfig = try? YAMLDecoder().decode(ServerConfig.self, from: data) {
            config = fileConfig
        }
        
        // Environment overrides
        if let portStr = Environment.get("PORT"), let port = Int(portStr) { config.port = port }
        if let path = Environment.get("PYTHON_PATH") { config.pythonPath = path }
        if let path = Environment.get("ANEMLL_SCRIPT_PATH") { config.scriptPath = path }
        if let path = Environment.get("ANEMLL_META_PATH") { config.metaPath = path }
        if let temp = Environment.get("TEMPERATURE") { config.temperature = temp }
        
        return config
    }
}

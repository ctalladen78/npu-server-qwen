import Foundation
import Vapor
import Yams

struct ServerConfig: Codable {
    var port: Int?
    var temperature: String?
    
    // CoreML specific paths
    var embedPath: String?
    var ffnPaths: [String]?
    var lmHeadPath: String?
    var tokenizerPath: String?
    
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
        if let temp = Environment.get("TEMPERATURE") { config.temperature = temp }
        
        // Basic env override for single paths if needed
        if let path = Environment.get("EMBED_PATH") { config.embedPath = path }
        if let path = Environment.get("LM_HEAD_PATH") { config.lmHeadPath = path }
        if let path = Environment.get("TOKENIZER_PATH") { config.tokenizerPath = path }
        
        return config
    }
}

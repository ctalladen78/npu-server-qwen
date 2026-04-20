import Foundation
import Tokenizers

actor TokenizationManager {
    private var tokenizer: Tokenizer?
    private let modelPath: URL
    
    init(modelPath: URL) {
        self.modelPath = modelPath
    }
    
    func load() async throws {
        self.tokenizer = try await AutoTokenizer.from(modelFolder: modelPath)
    }
    
    func isLoaded() -> Bool {
        return self.tokenizer != nil
    }
    
    func encode(_ text: String) throws -> [Int] {
        guard let tokenizer = self.tokenizer else {
            throw ConfigError.tokenizerNotLoaded
        }
        return tokenizer.encode(text: text)
    }
    
    func decode(_ tokens: [Int]) throws -> String {
        guard let tokenizer = self.tokenizer else {
            throw ConfigError.tokenizerNotLoaded
        }
        return tokenizer.decode(tokens: tokens)
    }
    
    enum ConfigError: Error {
        case tokenizerNotLoaded
    }
}

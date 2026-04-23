import XCTest
import Foundation
@testable import AnemllServer

final class NPUStressTests: XCTestCase {
    
    func testParallelSubagents() async throws {
        // Change this to test higher loads
        let maxWorkers = 5
        let numberOfTokensToGenerate = 15
        
        let modelDir = "/Users/cyrustalladen26/Documents/Antigravity-Claude/Anemll-fork/Anemll"
        
        // Let's print out what we're doing
        print("\n🚀 Preparing InferenceManager...")
        let manager = try InferenceManager(modelDir: modelDir)
        let tokenizer = try Tokenizer(
            vocabPath: "\(modelDir)/vocab.json",
            mergesPath: "\(modelDir)/merges.txt"
        )
        
        let promptText = "user: Tell me a short science fact about the NPU."
        let promptTokens = tokenizer.encode(text: promptText)
        
        print("🧠 Loaded Models and Tokenizer. Starting Stress Test with \(maxWorkers) parallel workers.")
        
        let startTime = Date()
        
        // We use an actor to safely track results
        actor ResultsTracker {
            var successes = 0
            var failures = 0
            
            func recordSuccess() { successes += 1 }
            func recordFailure() { failures += 1 }
        }
        
        let tracker = ResultsTracker()
        
        await withThrowingTaskGroup(of: Void.self) { group in
            for i in 1...maxWorkers {
                group.addTask {
                    let reqStartTime = Date()
                    do {
                        let sessionId = try await manager.createSession()
                        
                        class TokenCollector: @unchecked Sendable {
                            var tokens = [Int]()
                            let lock = NSLock()
                            func add(_ token: Int) {
                                lock.lock(); defer { lock.unlock() }
                                tokens.append(token)
                            }
                        }
                        let collector = TokenCollector()
                        
                        try await manager.generate(sessionId: sessionId, promptTokens: promptTokens, maxTokens: numberOfTokensToGenerate) { token in
                            collector.add(token)
                        }
                        
                        let responseText = tokenizer.decode(tokens: collector.tokens)
                        
                        let reqElapsed = Date().timeIntervalSince(reqStartTime)
                        print("✅ Worker \(i) completed in \(String(format: "%.2f", reqElapsed))s -> Generated \(collector.tokens.count) tokens")
                        
                        await tracker.recordSuccess()
                    } catch {
                        print("❌ Worker \(i) failed: \(error)")
                        await tracker.recordFailure()
                    }
                }
            }
        }
        
        let totalElapsed = Date().timeIntervalSince(startTime)
        let successes = await tracker.successes
        let failures = await tracker.failures
        
        print("🎯 Stress Test Complete! Total wall time: \(String(format: "%.2f", totalElapsed))s")
        print("📈 Successes: \(successes), Failures: \(failures)")
        
        XCTAssertEqual(failures, 0, "Expected 0 failures, got \(failures)")
        XCTAssertEqual(successes, maxWorkers, "Expected \(maxWorkers) successes, got \(successes)")
    }
}

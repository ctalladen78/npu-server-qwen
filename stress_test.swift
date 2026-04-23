import Foundation

let arguments = ProcessInfo.processInfo.arguments
let requestedWorkers = arguments.count > 1 ? (Int(arguments[1]) ?? 3) : 3
let maxWorkers = min(requestedWorkers, 3)
let endpoint = URL(string: "http://127.0.0.1:8080/v1/chat/completions")!


func getPayload(for workerId: Int) -> Data {
    let tasks = [
        1: "Write ThreeJS code for an outdoor stone staircase and a small balcony for a Tuscan house.",
        2: "Write ThreeJS code to render an outdoor patio and a wooden pergola with a grapevine backyard shade.",
        3: "Write ThreeJS code for high-detail terracotta roof tiles and textured stucco walls for a house."
    ]
    
    let prompt = tasks[workerId] ?? "Write general ThreeJS code."
    
    let payload: [String: Any] = [
        "messages": [
            ["role": "system", "content": "You are an expert web developer specializing in Three.js."],
            ["role": "user", "content": prompt + " Provide strictly the raw HTML/JS code."]
        ],
        "max_tokens": 800
    ]
    return try! JSONSerialization.data(withJSONObject: payload)
}


// Thread-safe actor to independently write shared state without race conditions
actor SharedFileLogger {
    static let shared = SharedFileLogger()
    private let fileHandle: FileHandle?
    
    init() {
        let fileURL = URL(fileURLWithPath: "test_output/shared_log.txt")
        try? Data().write(to: fileURL) // Reset file
        fileHandle = try? FileHandle(forWritingTo: fileURL)
    }
    
    func appendLog(_ message: String) {
        let logData = (message + "\n").data(using: .utf8)!
        fileHandle?.seekToEndOfFile()
        fileHandle?.write(logData)
    }
}

@Sendable func runStressTest() async {
    print("🚀 Starting Anemll Stress Test with \(maxWorkers) parallel subagent workers...")
    let startTime = Date()
    
    await withTaskGroup(of: (Int, Bool, Double).self) { group in
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 600 // 10 minutes
        let session = URLSession(configuration: config)
        
        for i in 1...maxWorkers {
            group.addTask {
                var request = URLRequest(url: endpoint)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = getPayload(for: i)
                
                let reqStart = Date()
                do {
                    let (data, response) = try await session.data(for: request)
                    let reqElapsed = Date().timeIntervalSince(reqStart)
                    if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 {
                        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let choices = json["choices"] as? [[String: Any]],
                           let first = choices.first,
                           let message = first["message"] as? [String: Any],
                           let content = message["content"] as? String {
                            
                            // Cleanup markdown block if present
                            var cleanContent = content
                            if cleanContent.hasPrefix("```html") {
                                cleanContent = cleanContent.replacingOccurrences(of: "```html", with: "")
                                cleanContent = cleanContent.replacingOccurrences(of: "```", with: "")
                            } else if cleanContent.hasPrefix("```") {
                                cleanContent = cleanContent.replacingOccurrences(of: "```", with: "")
                            }
                            
                            // Ensure directory exists
                            let fm = FileManager.default
                            let dir = URL(fileURLWithPath: "test_output")
                            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
                            
                            // Save file
                            let fileURL = dir.appendingPathComponent("worker_\(i).html")
                            try? cleanContent.write(to: fileURL, atomically: true, encoding: .utf8)
                            
                            let successMsg = "✅ Worker \(i) completed in \(String(format: "%.2f", reqElapsed))s -> Saved HTML to \(fileURL.lastPathComponent)"
                            print(successMsg)
                            await SharedFileLogger.shared.appendLog(successMsg)
                            
                        } else {
                            let warnMsg = "✅ Worker \(i) completed in \(String(format: "%.2f", reqElapsed))s, but response parsing failed."
                            print(warnMsg)
                            await SharedFileLogger.shared.appendLog(warnMsg)
                        }
                        return (i, true, reqElapsed)
                    } else {
                        let errMsg = "❌ Worker \(i) failed with response code: \((response as? HTTPURLResponse)?.statusCode ?? -1)"
                        print(errMsg)
                        await SharedFileLogger.shared.appendLog(errMsg)
                        return (i, false, reqElapsed)
                    }
                } catch {
                    let reqElapsed = Date().timeIntervalSince(reqStart)
                    let errMsg = "❌ Worker \(i) network error: \(error.localizedDescription)"
                    print(errMsg)
                    await SharedFileLogger.shared.appendLog(errMsg)
                    return (i, false, reqElapsed)
                }
            }
        }
        
        var successes = 0
        var failures = 0
        
        for await result in group {
            if result.1 { successes += 1 }
            else { failures += 1 }
        }
        
        let totalTime = Date().timeIntervalSince(startTime)
        print("\n🎯 Stress Test Complete!")
        print("Aggregate tokens requested: \(maxWorkers * 15)")
        print("Total wall clock time: \(String(format: "%.2f", totalTime))s")
        print("Successes: \(successes), Failures: \(failures)")
        
        exit(failures == 0 ? 0 : 1)
    }
}

Task {
    await runStressTest()
}

RunLoop.main.run()

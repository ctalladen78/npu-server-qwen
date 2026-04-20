import Foundation
import CoreML
import Accelerate

actor CoreMLEngine {
    let embedModel: MLModel
    let ffnChunks: [MLModel]
    let lmHeadModel: MLModel
    
    // CoreML KV Cache States
    var chunkStates: [MLState] = []
    
    let contextLength: Int
    let lmHeadSplits: Int
    
    // Pre-allocated Causal Mask MultiArray to avoid per-token reallocation
    private let cachedCausalMask: MLMultiArray
    
    init(embedURL: URL, ffnURLs: [URL], lmHeadURL: URL, contextLength: Int, lmHeadSplits: Int = 16) throws {
        self.contextLength = contextLength
        self.lmHeadSplits = lmHeadSplits
        
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        
        self.embedModel = try MLModel(contentsOf: embedURL, configuration: config)
        self.lmHeadModel = try MLModel(contentsOf: lmHeadURL, configuration: config)
        
        // Initialize the causal mask once
        self.cachedCausalMask = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: contextLength)], dataType: .float16)
        
        var chunks: [MLModel] = []
        var states: [MLState] = []
        
        for url in ffnURLs {
            let chunk = try MLModel(contentsOf: url, configuration: config)
            chunks.append(chunk)
            
            // Native state injection for macOS 15+ CoreML models
            let state = chunk.makeState()
            states.append(state)
        }
        
        self.ffnChunks = chunks
        self.chunkStates = states
    }
    
    func resetState() {
        self.chunkStates = ffnChunks.map { $0.makeState() }
    }
    
    func generateNextToken(inputID: Int, pos: Int) throws -> [Float] {
        // Fast update to pre-allocated causal mask using raw pointer
        let maskPointer = cachedCausalMask.dataPointer.bindMemory(to: Float16.self, capacity: contextLength)
        for i in 0..<contextLength {
            maskPointer[i] = (i <= pos) ? 0.0 : -10000.0
        }
        
        // 1. Embedding
        let embedInputArray = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let embedPointer = embedInputArray.dataPointer.bindMemory(to: Int32.self, capacity: 1)
        embedPointer[0] = Int32(inputID)
        
        let embedProvider = try MLDictionaryFeatureProvider(dictionary: ["input_ids": embedInputArray])
        let embedOutput = try embedModel.prediction(from: embedProvider)
        guard let hiddenStates = embedOutput.featureValue(for: "hidden_states")?.multiArrayValue else {
            throw EngineError.missingOutput("hidden_states from embedModel")
        }
        
        // 2. FFN Chunks (with stateful KV cache)
        var currentHiddenStates = hiddenStates
        
        let posArray = try MLMultiArray(shape: [1], dataType: .int32)
        let posPointer = posArray.dataPointer.bindMemory(to: Int32.self, capacity: 1)
        posPointer[0] = Int32(pos)
        
        for (index, chunk) in ffnChunks.enumerated() {
            let inputs: [String: Any] = [
                "hidden_states": currentHiddenStates,
                "position_ids": posArray,
                "causal_mask": cachedCausalMask,
                "current_pos": posArray
            ]
            let provider = try MLDictionaryFeatureProvider(dictionary: inputs)
            
            // Execute with MLState (KV cache)
            let state = chunkStates[index]
            let chunkOutput = try chunk.prediction(from: provider, using: state)
            
            guard let outHidden = chunkOutput.featureValue(for: "output_hidden_states")?.multiArrayValue else {
                throw EngineError.missingOutput("output_hidden_states from FFN chunk \(index)")
            }
            currentHiddenStates = outHidden
        }
        
        // 3. LM Head
        let lmProvider = try MLDictionaryFeatureProvider(dictionary: ["hidden_states": currentHiddenStates])
        let lmOutput = try lmHeadModel.prediction(from: lmProvider)
        
        // Concatenate split logits using fast zero-copy extraction
        var allLogits = [Float]()
        allLogits.reserveCapacity(lmHeadSplits * 9496) // Avoid reallocations
        
        for i in 1...lmHeadSplits {
            let key = "logits\(i)"
            guard let logitChunk = lmOutput.featureValue(for: key)?.multiArrayValue else {
                throw EngineError.missingOutput("\(key) from lmHeadModel")
            }
            appendFast(logitChunk, to: &allLogits)
        }
        
        return allLogits
    }
    
    /// Fast zero-copy conversion of MLMultiArray to [Float] using Accelerate
    private func appendFast(_ array: MLMultiArray, to destination: inout [Float]) {
        let count = array.count
        let ptr = array.dataPointer
        
        let startIndex = destination.count
        destination.append(contentsOf: repeatElement(0.0, count: count))
        
        destination.withUnsafeMutableBufferPointer { destPtr in
            let destSlice = destPtr.baseAddress!.advanced(by: startIndex)
            
            switch array.dataType {
            case .float16:
                let f16Ptr = ptr.bindMemory(to: Float16.self, capacity: count)
                // Use Accelerate to convert Float16 to Float32
                // Since vDSP doesn't have a direct f16->f32, we use a vectorized loop
                // which the compiler can SIMD-optimize better when given direct pointers.
                for i in 0..<count {
                    destSlice[i] = Float(f16Ptr[i])
                }
            case .float32:
                let f32Ptr = ptr.bindMemory(to: Float.self, capacity: count)
                destSlice.assign(from: f32Ptr, count: count)
            default:
                for i in 0..<count {
                    destSlice[i] = array[i].floatValue
                }
            }
        }
    }
    
    enum EngineError: Error {
        case missingOutput(String)
    }
}

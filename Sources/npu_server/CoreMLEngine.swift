import Foundation
import CoreML

actor CoreMLEngine {
    let embedModel: MLModel
    let ffnChunks: [MLModel]
    let lmHeadModel: MLModel
    
    // CoreML KV Cache States
    var chunkStates: [MLState] = []
    
    let contextLength: Int
    
    init(embedURL: URL, ffnURLs: [URL], lmHeadURL: URL, contextLength: Int) throws {
        self.contextLength = contextLength
        
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        
        self.embedModel = try MLModel(contentsOf: embedURL, configuration: config)
        self.lmHeadModel = try MLModel(contentsOf: lmHeadURL, configuration: config)
        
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
        let causalMask = try MLMultiArray(shape: [1, 1, 512, 1], dataType: .float16)
        
        // 1. Emdedding
        let embedInputArray = try MLMultiArray(shape: [1, 1], dataType: .int32)
        embedInputArray[0] = NSNumber(value: inputID)
        let embedProvider = try MLDictionaryFeatureProvider(dictionary: ["input_ids": embedInputArray])
        let embedOutput = try embedModel.prediction(from: embedProvider)
        guard let hiddenStates = embedOutput.featureValue(for: "hidden_states")?.multiArrayValue else {
            throw EngineError.missingOutput("hidden_states from embedModel")
        }
        
        // 2. FFN Chunks
        var currentHiddenStates = hiddenStates
        
        let posArray = try MLMultiArray(shape: [1], dataType: .int32)
        posArray[0] = NSNumber(value: pos)
        
        for (index, chunk) in ffnChunks.enumerated() {
            let inputs: [String: Any] = [
                "hidden_states": currentHiddenStates,
                "position_ids": posArray,
                "causal_mask": causalMask,
                "current_pos": posArray
            ]
            let provider = try MLDictionaryFeatureProvider(dictionary: inputs)
            
            // Execute with MLState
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
        guard let logits = lmOutput.featureValue(for: "output_logits")?.multiArrayValue else {
            throw EngineError.missingOutput("output_logits from lmHeadModel")
        }
        
        // Convert logits MultiArray to [Float]
        return convertToFloatArray(logits)
    }
    
    private func convertToFloatArray(_ array: MLMultiArray) -> [Float] {
        let count = array.count
        var floats = [Float](repeating: 0.0, count: count)
        
        // Depending on the coreml model output, it might be Double, Float32, or Float16
        switch array.dataType {
        case .float32:
            let ptr = array.dataPointer.bindMemory(to: Float.self, capacity: count)
            floats = Array(UnsafeBufferPointer(start: ptr, count: count))
        case .float16:
            // Convert Float16 to Float32 safely using vDSP or manual map
            for i in 0..<count {
                floats[i] = array[i].floatValue
            }
        case .double:
            for i in 0..<count {
                floats[i] = array[i].floatValue
            }
        default:
            for i in 0..<count {
                floats[i] = array[i].floatValue
            }
        }
        return floats
    }
    
    enum EngineError: Error {
        case missingOutput(String)
    }
}

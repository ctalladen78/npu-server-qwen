import Foundation
import Accelerate

public enum MathSampling {
    
    /// Applies temperature scaling and Nucleus (Top-P) sampling.
    public static func sampleToken(logits: [Float], temperature: Float, topP: Float = 0.9) -> Int {
        guard temperature > 0.0 else {
            return argmax(logits)
        }
        
        // 1. Scale by temperature
        let scaledLogits = scale(logits: logits, by: 1.0 / temperature)
        
        // 2. Softmax
        var probs = softmax(logits: scaledLogits)
        
        // 3. Top-P (Nucleus) Sampling
        if topP < 1.0 {
            probs = applyTopP(probs: probs, p: topP)
        }
        
        return randomSample(probabilities: probs)
    }
    
    private static func argmax(_ array: [Float]) -> Int {
        var maxValue: Float = 0.0
        var maxIndex: vDSP_Length = 0
        vDSP_maxvi(array, 1, &maxValue, &maxIndex, vDSP_Length(array.count))
        return Int(maxIndex)
    }
    
    private static func scale(logits: [Float], by scalar: Float) -> [Float] {
        var result = [Float](repeating: 0.0, count: logits.count)
        var scaleFactor = scalar
        vDSP_vsmul(logits, 1, &scaleFactor, &result, 1, vDSP_Length(logits.count))
        return result
    }
    
    private static func softmax(logits: [Float]) -> [Float] {
        var result = [Float](repeating: 0.0, count: logits.count)
        var maxValue: Float = 0.0
        var maxIndex: vDSP_Length = 0
        vDSP_maxvi(logits, 1, &maxValue, &maxIndex, vDSP_Length(logits.count))
        
        var negMax = -maxValue
        vDSP_vsadd(logits, 1, &negMax, &result, 1, vDSP_Length(logits.count))
        
        var n = Int32(logits.count)
        vvexpf(&result, result, &n)
        
        var sum: Float = 0.0
        vDSP_sve(result, 1, &sum, vDSP_Length(logits.count))
        
        var sumDiv: Float = 1.0 / (sum + 1e-9)
        vDSP_vsmul(result, 1, &sumDiv, &result, 1, vDSP_Length(logits.count))
        
        return result
    }
    
    private static func applyTopP(probs: [Float], p: Float) -> [Float] {
        // Sort probabilities in descending order
        let indexedProbs = probs.enumerated().sorted { $0.element > $1.element }
        
        var cumulativeP: Float = 0.0
        var cutoffIndex = indexedProbs.count - 1
        
        for (i, item) in indexedProbs.enumerated() {
            cumulativeP += item.element
            if cumulativeP >= p {
                cutoffIndex = i
                break
            }
        }
        
        var result = [Float](repeating: 0.0, count: probs.count)
        var newSum: Float = 0.0
        
        // Only keep tokens within the Top-P mass
        for i in 0...cutoffIndex {
            let item = indexedProbs[i]
            result[item.offset] = item.element
            newSum += item.element
        }
        
        // Re-normalize
        var scaleFactor = 1.0 / (newSum + 1e-9)
        vDSP_vsmul(result, 1, &scaleFactor, &result, 1, vDSP_Length(result.count))
        
        return result
    }
    
    private static func randomSample(probabilities: [Float]) -> Int {
        let randomValue = Float.random(in: 0..<1.0)
        var cumulative: Float = 0.0
        
        for (index, prob) in probabilities.enumerated() {
            cumulative += prob
            if randomValue <= cumulative {
                return index
            }
        }
        return probabilities.count - 1
    }
}

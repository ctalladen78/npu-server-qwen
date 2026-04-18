import Foundation
import Accelerate

public enum MathSampling {
    
    /// Applies temperature scaling to logits and samples the next token index.
    /// If temperature is 0, it returns the argmax.
    public static func sampleToken(logits: [Float], temperature: Float) -> Int {
        guard temperature > 0.0 else {
            return argmax(logits)
        }
        
        let scaledLogits = scale(logits: logits, by: 1.0 / temperature)
        let probs = softmax(logits: scaledLogits)
        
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
        
        // Find max for numerical stability
        var maxValue: Float = 0.0
        var maxIndex: vDSP_Length = 0
        vDSP_maxvi(logits, 1, &maxValue, &maxIndex, vDSP_Length(logits.count))
        
        // Subtract max
        var negMax = -maxValue
        vDSP_vsadd(logits, 1, &negMax, &result, 1, vDSP_Length(logits.count))
        
        // Compute exp
        var n = Int32(logits.count)
        vvexpf(&result, result, &n)
        
        // Sum exponentials
        var sum: Float = 0.0
        vDSP_sve(result, 1, &sum, vDSP_Length(logits.count))
        
        // Divide by sum
        var sumDiv: Float = 1.0 / (sum + 1e-9) // prevent div by zero
        vDSP_vsmul(result, 1, &sumDiv, &result, 1, vDSP_Length(logits.count))
        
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

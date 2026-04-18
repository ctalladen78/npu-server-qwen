# npu_server — Pure Swift + CoreML NPU Inference Server

High-performance, pure native Swift Vapor-based inference server for orchestrating CoreML Language Models over REST API.

## V3 Architecture (Native Swift)
This version completely eliminates the previous Python/`chat.py` subprocess overhead. It runs entirely native on macOS using:
- **`CoreMLEngine`**: Direct interfacing with `.mlmodelc` binaries using Apple's `MLState` (macOS 15+) for efficient Key-Value cache preservation.
- **`Accelerate / vDSP`**: Ultra-fast C-level multinomial logit sampling, Softmax, and Temperature scaling.
- **`swift-transformers`**: Native Swift BPE token encoding mapping (Hugging Face).

## Running

### Using `config.yaml`

Copy and customize `config.yaml` to your working directory:

```yaml
port: 8080
temperature: "0.3"

# Native CoreML Pipeline Paths
embedPath: "/path/to/your/models/embed.mlmodelc"
ffnPaths: 
  - "/path/to/your/models/ffn_0.mlmodelc"
  - "/path/to/your/models/ffn_1.mlmodelc"
lmHeadPath: "/path/to/your/models/lmhead.mlmodelc"
tokenizerPath: "/path/to/your/models/tokenizer"
```

Then run the server:
```bash
swift run npu_server serve --hostname 0.0.0.0 --port 8085
```

### Environment Variable Overrides
`PORT`, `TEMPERATURE`, `EMBED_PATH`, `LM_HEAD_PATH`, `TOKENIZER_PATH`

## API

### `POST /v1/chat/completions`
OpenAI-compatible chat completion endpoint.

```bash
curl -X POST http://localhost:8085/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"Hello"}]}'
```

## Stress Testing

Run the parallel subagent stress test:
```bash
swift stress_test.swift 3
```

## Integration with nanocode-go

```bash
cd nanocode-go
go run cmd/nanocode-go/main.go --provider local --worker-url http://0.0.0.0:8085 --workflow
```

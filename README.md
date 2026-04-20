# AnemllServer V3 (Pure Swift + CoreML)

High-performance, pure native Swift Vapor-based inference server for orchestrating CoreML Language Models over REST API.

**V3 Architecture Upgrade:**
This version completely eliminates the previous Python/`chat.py` subprocess overhead. It runs entirely native on macOS using:
- **`CoreMLEngine`**: Direct interfacing with `.mlmodelc` binaries using Apple's new `MLState` (macOS 15+) for efficient Key-Value cache preservation.
- **`Accelerate / vDSP`**: Ultra-fast C-level multinomial logit sampling, Softmax, and Temperature scaling.
- **`swift-transformers`**: Native Swift BPE token encoding mapping (Hugging Face).

## Running from another project directory

To run this server from anywhere and map it to your CoreML models, customize the `config.yaml`.

### Using `config.yaml`

Copy the provided `config.yaml` to your working directory (where you run the server from):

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
swift run AnemllServer
```

The server will automatically read the `config.yaml` in the current working directory and instantiate parallel background `QwenSubagent` actors to handle the inference load. You can also override parameters using environment variables:
`PORT`, `TEMPERATURE`.

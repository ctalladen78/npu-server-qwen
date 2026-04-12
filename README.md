# Swift Vapor NPU Server

A high-performance Swift Vapor server designed to provide parallel, NPU-accelerated inference for the `nanocode-go` ecosystem. This server acts as a bridge between Go-based orchestrators and Apple's Neural Engine (ANE) via the `Anemll` CoreML framework.

## 🚀 Key Features

- **OpenAI Compatible**: Implements the standard `POST /v1/chat/completions` endpoint for seamless integration with existing AI tools.
- **Parallel Inference**: Orchestrates a pool of `QwenSubagent` actors to execute multiple overlapping inference requests simultaneously.
- **NPU Optimized**: Leverages `Anemll` to achieve 100% NPU residency for token generation (approx. 27-30 tokens/second per worker).
- **Subagent Workflow Ready**: Specifically designed for the autonomous "planner-worker" architecture, allowing multiple subagents to work on isolated task branches.
- **Configurable**: Environment-driven paths and performance tuning via a `.env` file.

## 📋 Prerequisites

- **Swift 5.9+** (Vapor 4)
- **C-based Dependencies**: `curl`, `lsof`, `jq` (for testing scripts).
- **Python Inference Path**: An environment with `Anemll` and `coremltools` installed (configured in `.env`).

## ⚙️ Configuration

Create a `.env` file in the root of this directory (already provided in the template) to customize your local paths:

```env
# Paths to your local Anemll environment
PYTHON_PATH=/path/to/venv/bin/python3
ANEMLL_SCRIPT_PATH=/path/to/Anemll/chat.py
ANEMLL_META_PATH=/path/to/Anemll/meta.yaml

# Performance parameters
MAX_CONCURRENCY=3
TEMPERATURE=0.3
PORT=8085
```

## 🛠️ Build & Run

### 1. Build the Binary
```bash
swift build -c release
```

### 2. Run the Server
```bash
# Using Swift Run
swift run npu_server serve --hostname 0.0.0.0 --port 8085

# Or running the compiled binary directly
.build/release/npu_server serve
```

## 🧪 Testing

You can verify the server is active is active by hitting the OpenAI-compatible endpoint:

```bash
curl -X POST http://localhost:8085/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen-npu",
    "messages": [
      {"role": "user", "content": "Explain quantum computing in one sentence."}
    ]
  }'
```

## 📊 Stress Testing

Included in the parent directory are stress testing scripts (`stress_test_parallel.sh` and `stress_test_integration.sh`) that benchmark the aggregate throughput across multiple concurrent workers.

## 🛡️ License
MIT

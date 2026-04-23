# AnemllServer

Swift Vapor-based inference server for orchestrating parallel Python NPU subagents.

## Running from another project directory

To run this server from anywhere and point it to the correct Python virtual environment, inference script, and model parameters, you can customize the configuration.

### Using `config.yaml`

Copy the provided `config.yaml` to your working directory (where you run the server from):

```yaml
port: 8080
pythonPath: "/path/to/your/.venv/bin/python3"
scriptPath: "/path/to/your/Anemll/chat.py"
metaPath: "/path/to/your/Anemll/meta.yaml"
temperature: "0.3"
```

Then run the server:
```bash
swift run AnemllServer
```

The server will automatically read the `config.yaml` in the current working directory. You can also override parameters using environment variables:
`PORT`, `PYTHON_PATH`, `ANEMLL_SCRIPT_PATH`, `ANEMLL_META_PATH`, `TEMPERATURE`.

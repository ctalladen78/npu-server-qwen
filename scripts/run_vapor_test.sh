#!/bin/bash
echo "Starting Vapor NPU Server..."
cd /.build/debug/npu_server serve --env development --hostname 0.0.0.0 --port 8085 > vapor_server.log 2>&1 &
SERVER_PID=$!

echo "Waiting for server to initialize..."
sleep 5

echo "Sending parallel test request..."
START_TIME=$(date +%s)
curl -s -X POST http://0.0.0.0:8085/generate_parallel \
  -H "Content-Type: application/json" \
  -d '{
    "prompts": [
      "Explain the theory of relativity briefly.",
      "What are the main components of a computer?",
      "Write a short poem about the ocean.",
      "Summarize the history of Rome."
    ]
  }' > test_results.json

END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

echo "Test completed in $DURATION seconds."
echo ""
echo "==== Server Logs ===="
tail -n 10 vapor_server.log
echo ""
echo "==== Parallel Test Results ===="
cat test_results.json

echo ""
echo "Shutting down Vapor server (PID $SERVER_PID)..."
kill $SERVER_PID
echo "Done."

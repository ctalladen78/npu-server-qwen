#!/bin/bash
set -euo pipefail

# ============================================================
# Stress Test: nanocode-go + Vapor NPU Server
# Main Brain: Qwen 3.5-4B @ http://localhost:8080
# Worker:     Vapor NPU Server @ http://localhost:8085
# Max Workers: 2
# ============================================================

LOG_DIR="~/stress_logs"
mkdir -p "$LOG_DIR"

VAPOR_BIN="~/npu_server/.build/debug/npu_server"
MAIN_BRAIN_URL="http://localhost:8080"
WORKER_URL="http://localhost:8085"

echo "============================================"
echo " STRESS TEST: Parallel NPU Orchestration"
echo " $(date)"
echo "============================================"

# ── Step 0: Pre-flight checks ──
echo ""
echo "[PREFLIGHT] Checking Qwen 4B main brain at $MAIN_BRAIN_URL..."
if ! curl -s --max-time 5 "$MAIN_BRAIN_URL/v1/models" > /dev/null 2>&1; then
    echo "[FATAL] Qwen 4B server not responding at $MAIN_BRAIN_URL"
    echo "  Run: bash ~/Documents/Kilo-Qwen/output-Apr6/serve_tq_qwen3.5-4b.sh"
    exit 1
fi
echo "[OK] Main brain alive."

# ── Step 1: Start Vapor NPU Server ──
echo ""
echo "[BOOT] Starting Vapor NPU Server on port 8085..."
$VAPOR_BIN serve --env production --hostname 0.0.0.0 --port 8085 > "$LOG_DIR/vapor_server.log" 2>&1 &
VAPOR_PID=$!
sleep 3

if ! kill -0 $VAPOR_PID 2>/dev/null; then
    echo "[FATAL] Vapor server failed to start. Check $LOG_DIR/vapor_server.log"
    exit 1
fi
echo "[OK] Vapor NPU Server running (PID $VAPOR_PID)."

# ── Step 2: Capture baseline memory ──
echo ""
echo "[BASELINE] Capturing memory snapshot..."
BASELINE_MEM=$(ps -o rss= -p $VAPOR_PID | tr -d ' ')
echo "  Vapor RSS baseline: ${BASELINE_MEM} KB"

# Also capture system-wide memory
vm_stat | head -5 > "$LOG_DIR/baseline_vmstat.txt"
echo "  System vmstat saved to $LOG_DIR/baseline_vmstat.txt"

# ── Step 3: Sequential single-request latency (baseline) ──
echo ""
echo "============================================"
echo " TEST 1: Sequential Baseline (1 request)"
echo "============================================"

SEQ_START=$(date +%s)
SEQ_BODY=$(curl -s -X POST "$WORKER_URL/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen-npu",
    "messages": [{"role": "user", "content": "What is 2+2? Answer in one word."}]
  }')
SEQ_END=$(date +%s)
SEQ_TIME=$((SEQ_END - SEQ_START))

echo "  Latency: ${SEQ_TIME}s"
echo "  Response: $(echo "$SEQ_BODY" | head -c 200)..."
echo "$SEQ_BODY" > "$LOG_DIR/test1_sequential.json"

# ── Step 4: Parallel stress (2 concurrent workers) ──
echo ""
echo "============================================"
echo " TEST 2: Parallel Stress (2 concurrent)"
echo "============================================"

PROMPTS=(
  "Explain quantum computing in 3 sentences."
  "Write a function in Python that reverses a linked list."
)

PAR_START=$(date +%s)

for i in "${!PROMPTS[@]}"; do
  (
    PROMPT="${PROMPTS[$i]}"
    WORKER_START=$(date +%s)
    RESULT=$(curl -s -X POST "$WORKER_URL/v1/chat/completions" \
      -H "Content-Type: application/json" \
      -d "$(printf '{"model":"qwen-npu","messages":[{"role":"user","content":"%s"}]}' "$PROMPT")")
    WORKER_END=$(date +%s)
    ELAPSED=$((WORKER_END - WORKER_START))
    echo "  Worker $i completed in ${ELAPSED}s"
    echo "$RESULT" > "$LOG_DIR/test2_worker_${i}.json"
  ) &
done
wait

PAR_END=$(date +%s)
PAR_DURATION=$((PAR_END - PAR_START))
echo "  Total wall-clock time for 2 parallel: ${PAR_DURATION}s"

# ── Step 5: Burst stress (4 rapid-fire concurrent) ──
echo ""
echo "============================================"
echo " TEST 3: Burst (4 concurrent requests)"  
echo "============================================"

BURST_PROMPTS=(
  "Name 3 planets."
  "What is the speed of light?"
  "Define recursion in one sentence."
  "What year did WW2 end?"
)

BURST_START=$(date +%s)

for i in "${!BURST_PROMPTS[@]}"; do
  (
    PROMPT="${BURST_PROMPTS[$i]}"
    RESULT=$(curl -s -X POST "$WORKER_URL/v1/chat/completions" \
      -H "Content-Type: application/json" \
      -d "$(printf '{"model":"qwen-npu","messages":[{"role":"user","content":"%s"}]}' "$PROMPT")")
    echo "$RESULT" > "$LOG_DIR/test3_burst_${i}.json"
    echo "  Burst worker $i done."
  ) &
done
wait

BURST_END=$(date +%s)
BURST_DURATION=$((BURST_END - BURST_START))
echo "  Total wall-clock time for 4 burst: ${BURST_DURATION}s"

# ── Step 6: Memory leak check ──
echo ""
echo "============================================"
echo " TEST 4: Memory Leak Analysis"
echo "============================================"

POST_MEM=$(ps -o rss= -p $VAPOR_PID 2>/dev/null | tr -d ' ')
if [ -z "$POST_MEM" ]; then
    echo "  [WARN] Vapor process died during stress test!"
    POST_MEM=0
fi

MEM_DELTA=$((POST_MEM - BASELINE_MEM))
echo "  Vapor RSS baseline: ${BASELINE_MEM} KB"
echo "  Vapor RSS after:    ${POST_MEM} KB"
echo "  Memory delta:       ${MEM_DELTA} KB"

if [ $MEM_DELTA -gt 102400 ]; then
    echo "  [WARNING] Memory grew >100MB — possible leak"
elif [ $MEM_DELTA -gt 51200 ]; then
    echo "  [CAUTION] Memory grew >50MB — monitor further"
else
    echo "  [OK] Memory growth within normal bounds"
fi

vm_stat | head -5 > "$LOG_DIR/post_vmstat.txt"

# ── Step 7: Throughput summary ──
echo ""
echo "============================================"
echo " THROUGHPUT SUMMARY"
echo "============================================"

echo "  Sequential (1 req):    ${SEQ_TIME}s"
echo "  Parallel   (2 req):    ${PAR_DURATION}s wall-clock"
echo "  Burst      (4 req):    ${BURST_DURATION}s wall-clock"

if [ "$PAR_DURATION" -gt 0 ]; then
    PARALLEL_RPS=$(echo "scale=2; 2 / $PAR_DURATION" | bc 2>/dev/null || echo "N/A")
    echo "  Parallel throughput:   ${PARALLEL_RPS} req/s"
fi
if [ "$BURST_DURATION" -gt 0 ]; then
    BURST_RPS=$(echo "scale=2; 4 / $BURST_DURATION" | bc 2>/dev/null || echo "N/A")
    echo "  Burst throughput:      ${BURST_RPS} req/s"
fi

# Check if parallel was actually faster than 2x sequential
echo ""
echo "  Parallelism efficiency:"
echo "  If 2-worker parallel ≈ sequential time → TRUE parallelism"
echo "  If 2-worker parallel ≈ 2x sequential   → serial (no parallelism)"

# ── Step 8: Vapor server logs ──
echo ""
echo "============================================"
echo " VAPOR SERVER LOGS (last 20 lines)"
echo "============================================"
tail -20 "$LOG_DIR/vapor_server.log"

# ── Cleanup ──
echo ""
echo "[CLEANUP] Shutting down Vapor NPU Server (PID $VAPOR_PID)..."
kill $VAPOR_PID 2>/dev/null || true
wait $VAPOR_PID 2>/dev/null || true
echo "[DONE] Stress test complete. All logs in: $LOG_DIR/"

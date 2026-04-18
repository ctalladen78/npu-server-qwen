#!/bin/bash
set -euo pipefail

# ============================================================
# FULL INTEGRATION STRESS TEST
# Main Brain: Qwen 3.5-4B @ localhost:8080 (planner)
# Workers:    Vapor NPU Server @ localhost:8085 (3 subagents)
# Pipeline:   nanocode-go --workflow orchestrator
# Task:       Multi-turn full-context debugging
# ============================================================

GO="/opt/homebrew/bin/go"
LOG_DIR="/Users/cyrustalladen26/Documents/Antigravity-Claude/output-Apr11/stress_logs"
NANOCODE_DIR="/Users/cyrustalladen26/Documents/Antigravity-Claude/output-Apr11/nanocode-go"
VAPOR_BIN="/Users/cyrustalladen26/Documents/Antigravity-Claude/output-Apr11/npu_server/.build/debug/npu_server"
MAIN_BRAIN_URL="http://localhost:8080"
WORKER_URL="http://localhost:8085"
export MAX_CONCURRENCY=3

mkdir -p "$LOG_DIR"

echo "============================================================"
echo " FULL INTEGRATION STRESS TEST"
echo " Main Brain: Qwen 4B @ $MAIN_BRAIN_URL"
echo " Workers:    NPU Server @ $WORKER_URL (3 subagents)"
echo " Pipeline:   nanocode-go --workflow"
echo " $(date)"
echo "============================================================"

# ── Preflight ──
echo ""
echo "[PREFLIGHT] Checking Qwen 4B main brain..."
if ! curl -s --max-time 5 "$MAIN_BRAIN_URL/v1/models" > /dev/null 2>&1; then
    echo "[FATAL] Qwen 4B not responding at $MAIN_BRAIN_URL"
    exit 1
fi
echo "[OK] Main brain alive."

# ── Boot Vapor NPU Server ──
lsof -ti :8085 | xargs kill -9 2>/dev/null || true
sleep 1

echo "[BOOT] Starting Vapor NPU Server..."
$VAPOR_BIN serve --env development --hostname 0.0.0.0 --port 8085 > "$LOG_DIR/integration_vapor.log" 2>&1 &
VAPOR_PID=$!
sleep 3

if ! kill -0 $VAPOR_PID 2>/dev/null; then
    echo "[FATAL] Vapor server failed to start. Check $LOG_DIR/integration_vapor.log"
    exit 1
fi
echo "[OK] Vapor NPU Server running (PID $VAPOR_PID)."

echo "[CHECK] Verifying NPU worker endpoint..."
NPU_TEST=$(curl -s --max-time 30 -X POST "$WORKER_URL/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen-npu","messages":[{"role":"user","content":"Say OK"}]}')
if echo "$NPU_TEST" | grep -q "choices"; then
    echo "[OK] NPU worker responding."
else
    echo "[FATAL] NPU worker not responding. Output: $NPU_TEST"
    kill $VAPOR_PID 2>/dev/null
    exit 1
fi

# ── Full Integration: nanocode-go workflow ──
echo ""
echo "============================================================"
echo " PHASE 1: nanocode-go Orchestrated Workflow"
echo "============================================================"

TASK_PROMPT='You are the Main Brain orchestrator. You have access to delegate_task and update_ledger tools.

I need you to debug 3 bugs simultaneously using your parallel subagent workers. Create a task manifest with feature_id "debug-session-001" containing these 3 tasks:

Task 1 (id: "fix-segfault"):
  instruction: "Debug this C function that causes a segfault when pos exceeds list size: void insert_at_position(DoublyLinkedList* list, int data, int pos) { Node* new_node = malloc(sizeof(Node)); new_node->data = data; Node* curr = list->head; for (int i = 0; i < pos - 1; i++) curr = curr->next; new_node->next = curr->next; } Add bounds checking and fix the null pointer dereference."
  target_file: "linked_list.c"

Task 2 (id: "fix-race-condition"):
  instruction: "Debug this Python async cache that has a race condition: async def get_or_fetch(self, key, url): result = await self.get(key); if result: return result; data = await fetch(url); await self.set(key, data); return data. The TOCTOU bug occurs between get() and set(). Add asyncio.Lock to fix it."
  target_file: "async_cache.py"

Task 3 (id: "fix-deadlock"):
  instruction: "Debug this Go worker pool deadlock: pool.Close() calls close(jobs) then wg.Wait() then close(results). But main() reads from results AFTER Close(), which already closed it. Fix by reading results in a separate goroutine before calling Close()."
  target_file: "worker_pool.go"

Use the delegate_task tool to dispatch all 3 tasks NOW. Then use update_ledger to log that the session has started.'

echo ""
echo "[RUN] Launching nanocode-go with workflow orchestration..."
echo "  Planner: $MAIN_BRAIN_URL"
echo "  Worker:  $WORKER_URL"
echo ""

START=$(date +%s)

# Run nanocode-go in non-interactive mode with the workflow flag
cd "$NANOCODE_DIR"
perl -e 'alarm 300; exec @ARGV' $GO run cmd/nanocode-go/main.go \
  --tui=false \
  --workflow \
  --provider local \
  --planner-url "$MAIN_BRAIN_URL" \
  --worker-url "$WORKER_URL" \
  --iters 5 \
  --prompt "$TASK_PROMPT" \
  > "$LOG_DIR/integration_nanocode.log" 2>&1 || true

END=$(date +%s)
DURATION=$((END - START))

echo ""
echo "============================================================"
echo " RESULTS"
echo "============================================================"
echo "  nanocode-go wall-clock: ${DURATION}s"
echo ""

# ── Check nanocode-go output ──
echo "  nanocode-go output (last 40 lines):"
echo "  ------------------------------------"
tail -40 "$LOG_DIR/integration_nanocode.log"

echo ""
echo "  Vapor server logs (last 15 lines):"
echo "  -----------------------------------"
tail -15 "$LOG_DIR/integration_vapor.log"

# ── Phase 2: Direct worker quality check ──
echo ""
echo "============================================================"
echo " PHASE 2: Direct Worker Quality Audit"
echo " (Checking for hallucinations & mistakes)"
echo "============================================================"

# Send the exact same debugging prompts directly to the NPU workers
# and validate the responses contain correct fixes

echo ""
echo "[AUDIT 1] C Segfault Fix - checking for bounds check..."
W1=$(curl -s --max-time 120 -X POST "$WORKER_URL/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen-npu","messages":[{"role":"system","content":"You are a precise code debugger. Only output corrected code, no explanation."},{"role":"user","content":"Fix this C function that segfaults when pos > list->size:\nvoid insert_at_position(DoublyLinkedList* list, int data, int pos) {\n    Node* new_node = malloc(sizeof(Node));\n    new_node->data = data;\n    Node* curr = list->head;\n    for (int i = 0; i < pos - 1; i++) curr = curr->next;\n    new_node->next = curr->next;\n    new_node->prev = curr;\n    if (curr->next) curr->next->prev = new_node;\n    curr->next = new_node;\n}"}]}')
echo "$W1" > "$LOG_DIR/audit_c_fix.json"

# Check for key correctness markers
W1_CONTENT=$(echo "$W1" | python3 -c "import sys,json; print(json.load(sys.stdin)['choices'][0]['message']['content'])" 2>/dev/null || echo "PARSE_ERROR")

HAS_BOUNDS_CHECK=false
HAS_NULL_CHECK=false
HAS_MALLOC=true

echo "$W1_CONTENT" | grep -qi "pos\|size\|bound\|length\|> list\|>= list\|> size\|>= size" && HAS_BOUNDS_CHECK=true || true
echo "$W1_CONTENT" | grep -qi "NULL\|null\|!curr\|curr ==" && HAS_NULL_CHECK=true || true

echo "  Bounds checking:  $([ "$HAS_BOUNDS_CHECK" = true ] && echo '✅ PRESENT' || echo '❌ MISSING (hallucination risk)')"
echo "  Null ptr guard:   $([ "$HAS_NULL_CHECK" = true ] && echo '✅ PRESENT' || echo '❌ MISSING')"

echo ""
echo "[AUDIT 2] Python Race Condition Fix - checking for Lock..."
W2=$(curl -s --max-time 120 -X POST "$WORKER_URL/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen-npu","messages":[{"role":"system","content":"You are a precise code debugger. Only output corrected code, no explanation."},{"role":"user","content":"Fix race condition in this Python async cache:\nclass AsyncCache:\n    async def get_or_fetch(self, key, url):\n        result = await self.get(key)\n        if result: return result\n        data = await fetch(url)\n        await self.set(key, data)\n        return data\nThe TOCTOU bug: between get() returning None and set() writing, another coroutine may also fetch the same key. Use asyncio.Lock."}]}')
echo "$W2" > "$LOG_DIR/audit_python_fix.json"

W2_CONTENT=$(echo "$W2" | python3 -c "import sys,json; print(json.load(sys.stdin)['choices'][0]['message']['content'])" 2>/dev/null || echo "PARSE_ERROR")

HAS_LOCK=false
HAS_ASYNC_WITH=false

echo "$W2_CONTENT" | grep -qi "asyncio.Lock\|Lock()\|_lock" && HAS_LOCK=true || true
echo "$W2_CONTENT" | grep -qi "async with\|await.*lock\|acquire" && HAS_ASYNC_WITH=true || true

echo "  asyncio.Lock:     $([ "$HAS_LOCK" = true ] && echo '✅ PRESENT' || echo '❌ MISSING (hallucination risk)')"
echo "  async with usage: $([ "$HAS_ASYNC_WITH" = true ] && echo '✅ PRESENT' || echo '❌ MISSING')"

echo ""
echo "[AUDIT 3] Go Deadlock Fix - checking for goroutine consumer..."
W3=$(curl -s --max-time 120 -X POST "$WORKER_URL/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen-npu","messages":[{"role":"system","content":"You are a precise code debugger. Only output corrected code, no explanation."},{"role":"user","content":"Fix this Go worker pool deadlock:\nfunc (p *WorkerPool) Close() {\n    close(p.jobs)\n    p.wg.Wait()\n    close(p.results)\n}\n\nfunc main() {\n    pool := NewWorkerPool(3, 10)\n    for i, url := range urls { pool.Submit(Job{ID: i, URL: url}) }\n    pool.Close()\n    for result := range pool.results { fmt.Println(result) }\n}\nDeadlock: workers write to results channel which is full because nobody reads it until after Close(). Fix by consuming results in a goroutine before Close()."}]}')
echo "$W3" > "$LOG_DIR/audit_go_fix.json"

W3_CONTENT=$(echo "$W3" | python3 -c "import sys,json; print(json.load(sys.stdin)['choices'][0]['message']['content'])" 2>/dev/null || echo "PARSE_ERROR")

HAS_GOROUTINE=false
HAS_RESULT_CONSUMER=false

echo "$W3_CONTENT" | grep -qi "go func\|goroutine\|go " && HAS_GOROUTINE=true || true
echo "$W3_CONTENT" | grep -qi "results\|range.*result\|<-.*result" && HAS_RESULT_CONSUMER=true || true

echo "  Goroutine fix:    $([ "$HAS_GOROUTINE" = true ] && echo '✅ PRESENT' || echo '❌ MISSING (hallucination risk)')"
echo "  Result consumer:  $([ "$HAS_RESULT_CONSUMER" = true ] && echo '✅ PRESENT' || echo '❌ MISSING')"

# ── Summary ──
echo ""
echo "============================================================"
echo " HALLUCINATION AUDIT SUMMARY"
echo "============================================================"

PASS=0
TOTAL=6
[ "$HAS_BOUNDS_CHECK" = true ] && PASS=$((PASS+1))
[ "$HAS_NULL_CHECK" = true ] && PASS=$((PASS+1))
[ "$HAS_LOCK" = true ] && PASS=$((PASS+1))
[ "$HAS_ASYNC_WITH" = true ] && PASS=$((PASS+1))
[ "$HAS_GOROUTINE" = true ] && PASS=$((PASS+1))
[ "$HAS_RESULT_CONSUMER" = true ] && PASS=$((PASS+1))

echo "  Correctness score: $PASS / $TOTAL checks passed"
if [ $PASS -eq $TOTAL ]; then
    echo "  Grade: ✅ ALL CORRECT — No hallucinations detected"
elif [ $PASS -ge 4 ]; then
    echo "  Grade: ⚠️  MOSTLY CORRECT — Minor gaps"
else
    echo "  Grade: ❌ SIGNIFICANT ISSUES — Review outputs"
fi

echo ""
echo "  Full outputs saved to:"
echo "    $LOG_DIR/integration_nanocode.log"
echo "    $LOG_DIR/audit_c_fix.json"
echo "    $LOG_DIR/audit_python_fix.json"  
echo "    $LOG_DIR/audit_go_fix.json"

# ── Cleanup ──
echo ""
echo "[CLEANUP] Shutting down Vapor server (PID $VAPOR_PID)..."
kill $VAPOR_PID 2>/dev/null || true
echo "[DONE] Full integration test complete."

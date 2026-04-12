#!/bin/bash
set -euo pipefail

# ============================================================
# Context Window Stress Test: Multi-Turn Debugging Tasks
# Workers: 3 concurrent via Vapor NPU Server @ :8085
# Context Target: Maximize 2048 token window
# ============================================================

LOG_DIR="/stress_logs"
mkdir -p "$LOG_DIR"

VAPOR_BIN="~/npu_server/.build/debug/npu_server"
WORKER_URL="http://localhost:8085"

echo "============================================"
echo " CONTEXT WINDOW STRESS TEST"
echo " Multi-Turn Debugging @ ctx2048"
echo " $(date)"
echo "============================================"

# Kill any stale server
lsof -ti :8085 | xargs kill -9 2>/dev/null || true
sleep 1

# Boot server
echo "[BOOT] Starting Vapor NPU Server..."
$VAPOR_BIN serve --env development --hostname 0.0.0.0 --port 8085 > "$LOG_DIR/ctx_test_server.log" 2>&1 &
VAPOR_PID=$!
sleep 3

if ! kill -0 $VAPOR_PID 2>/dev/null; then
    echo "[FATAL] Server failed to start"
    exit 1
fi
echo "[OK] Server running (PID $VAPOR_PID)"

# ── Worker 1: Debug a segfault in C code (long context) ──
PROMPT_1='You are debugging a segmentation fault. Here is the C code:

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct Node {
    int data;
    struct Node* next;
    struct Node* prev;
} Node;

typedef struct {
    Node* head;
    Node* tail;
    int size;
} DoublyLinkedList;

DoublyLinkedList* create_list() {
    DoublyLinkedList* list = malloc(sizeof(DoublyLinkedList));
    list->head = NULL;
    list->tail = NULL;
    list->size = 0;
    return list;
}

void insert_at_position(DoublyLinkedList* list, int data, int pos) {
    Node* new_node = malloc(sizeof(Node));
    new_node->data = data;
    if (pos == 0) {
        new_node->next = list->head;
        new_node->prev = NULL;
        if (list->head) list->head->prev = new_node;
        list->head = new_node;
        if (!list->tail) list->tail = new_node;
    } else {
        Node* curr = list->head;
        for (int i = 0; i < pos - 1; i++) curr = curr->next;
        new_node->next = curr->next;
        new_node->prev = curr;
        if (curr->next) curr->next->prev = new_node;
        curr->next = new_node;
        if (!new_node->next) list->tail = new_node;
    }
    list->size++;
}

void delete_node(DoublyLinkedList* list, int data) {
    Node* curr = list->head;
    while (curr && curr->data != data) curr = curr->next;
    if (!curr) return;
    if (curr->prev) curr->prev->next = curr->next;
    else list->head = curr->next;
    if (curr->next) curr->next->prev = curr->prev;
    else list->tail = curr->prev;
    free(curr);
    list->size--;
}

void reverse_list(DoublyLinkedList* list) {
    Node* curr = list->head;
    Node* temp = NULL;
    while (curr) {
        temp = curr->prev;
        curr->prev = curr->next;
        curr->next = temp;
        curr = curr->prev;
    }
    temp = list->head;
    list->head = list->tail;
    list->tail = temp;
}

void print_list(DoublyLinkedList* list) {
    Node* curr = list->head;
    while (curr) {
        printf("%d <-> ", curr->data);
        curr = curr->next;
    }
    printf("NULL\n");
}

int main() {
    DoublyLinkedList* list = create_list();
    insert_at_position(list, 10, 0);
    insert_at_position(list, 20, 1);
    insert_at_position(list, 30, 2);
    insert_at_position(list, 15, 1);
    print_list(list);
    delete_node(list, 20);
    print_list(list);
    insert_at_position(list, 25, 5);
    print_list(list);
    reverse_list(list);
    print_list(list);
    delete_node(list, 99);
    print_list(list);
    return 0;
}
```

The program crashes with SIGSEGV at `insert_at_position(list, 25, 5)` when pos exceeds list size. Find the bug, explain why it crashes, and provide a corrected version of insert_at_position with bounds checking.'

# ── Worker 2: Debug a Python async race condition ──
PROMPT_2='Debug this Python asyncio code that has a race condition causing data corruption in a shared cache:

```python
import asyncio
import aiohttp
import json
from typing import Dict, Optional

class AsyncCache:
    def __init__(self, max_size: int = 100):
        self.cache: Dict[str, dict] = {}
        self.max_size = max_size
        self.hit_count = 0
        self.miss_count = 0

    async def get(self, key: str) -> Optional[dict]:
        if key in self.cache:
            self.hit_count += 1
            return self.cache[key]
        self.miss_count += 1
        return None

    async def set(self, key: str, value: dict):
        if len(self.cache) >= self.max_size:
            oldest = next(iter(self.cache))
            del self.cache[oldest]
        self.cache[key] = value

    async def get_or_fetch(self, key: str, url: str) -> dict:
        result = await self.get(key)
        if result is not None:
            return result
        async with aiohttp.ClientSession() as session:
            async with session.get(url) as resp:
                data = await resp.json()
        await self.set(key, data)
        return data

async def process_batch(cache: AsyncCache, items: list):
    tasks = []
    for item in items:
        task = asyncio.create_task(
            cache.get_or_fetch(item["id"], item["url"])
        )
        tasks.append(task)
    results = await asyncio.gather(*tasks)
    return results

async def main():
    cache = AsyncCache(max_size=50)
    items = [
        {"id": f"item_{i}", "url": f"https://api.example.com/data/{i}"}
        for i in range(200)
    ]
    batches = [items[i:i+20] for i in range(0, len(items), 20)]
    all_results = []
    for batch in batches:
        results = await process_batch(cache, batch)
        all_results.extend(results)
    print(f"Processed {len(all_results)} items")
    print(f"Cache hits: {cache.hit_count}, misses: {cache.miss_count}")

asyncio.run(main())
```

Identify all race conditions, explain how asyncio cooperative multitasking causes them despite the GIL, and provide a fixed version using asyncio.Lock for thread safety.'

# ── Worker 3: Debug a Go goroutine deadlock ──
PROMPT_3='Debug this Go program that deadlocks when processing concurrent HTTP requests through a worker pool:

```go
package main

import (
    "fmt"
    "net/http"
    "sync"
    "time"
)

type WorkerPool struct {
    jobs    chan Job
    results chan Result
    wg      sync.WaitGroup
    mu      sync.Mutex
    active  int
}

type Job struct {
    ID  int
    URL string
}

type Result struct {
    JobID  int
    Status int
    Error  error
}

func NewWorkerPool(workers, bufferSize int) *WorkerPool {
    pool := &WorkerPool{
        jobs:    make(chan Job, bufferSize),
        results: make(chan Result, bufferSize),
    }
    for i := 0; i < workers; i++ {
        pool.wg.Add(1)
        go pool.worker(i)
    }
    return pool
}

func (p *WorkerPool) worker(id int) {
    defer p.wg.Done()
    for job := range p.jobs {
        p.mu.Lock()
        p.active++
        p.mu.Unlock()

        client := &http.Client{Timeout: 5 * time.Second}
        resp, err := client.Get(job.URL)
        status := 0
        if resp != nil {
            status = resp.StatusCode
            resp.Body.Close()
        }
        p.results <- Result{JobID: job.ID, Status: status, Error: err}

        p.mu.Lock()
        p.active--
        p.mu.Unlock()
    }
}

func (p *WorkerPool) Submit(job Job) {
    p.jobs <- job
}

func (p *WorkerPool) Close() {
    close(p.jobs)
    p.wg.Wait()
    close(p.results)
}

func main() {
    pool := NewWorkerPool(3, 10)

    urls := []string{
        "https://httpbin.org/delay/1",
        "https://httpbin.org/delay/2",
        "https://httpbin.org/status/404",
        "https://httpbin.org/delay/1",
        "https://httpbin.org/status/500",
    }

    for i, url := range urls {
        pool.Submit(Job{ID: i, URL: url})
    }

    pool.Close()

    for result := range pool.results {
        fmt.Printf("Job %d: status=%d err=%v\n", result.JobID, result.Status, result.Error)
    }
}
```

Explain why this deadlocks, identify the channel synchronization bug, and provide the corrected version with proper goroutine coordination.'

echo ""
echo "============================================"
echo " Launching 3 concurrent debug workers"
echo " (maximizing ctx2048 window)"
echo "============================================"

START=$(date +%s)

# Worker 1: C segfault debug
(
  W_START=$(date +%s)
  RESULT=$(curl -s --max-time 180 -X POST "$WORKER_URL/v1/chat/completions" \
    -H "Content-Type: application/json" \
    -d "$(jq -n --arg p "$PROMPT_1" '{"model":"qwen-npu","messages":[{"role":"user","content":$p}]}')")
  W_END=$(date +%s)
  echo "$RESULT" > "$LOG_DIR/ctx_worker1_c_debug.json"
  CHARS=$(echo "$RESULT" | wc -c | tr -d ' ')
  echo "[W1 C-Debug]     ${CHARS} chars in $((W_END - W_START))s"
) &

# Worker 2: Python async debug
(
  W_START=$(date +%s)
  RESULT=$(curl -s --max-time 180 -X POST "$WORKER_URL/v1/chat/completions" \
    -H "Content-Type: application/json" \
    -d "$(jq -n --arg p "$PROMPT_2" '{"model":"qwen-npu","messages":[{"role":"user","content":$p}]}')")
  W_END=$(date +%s)
  echo "$RESULT" > "$LOG_DIR/ctx_worker2_python_debug.json"
  CHARS=$(echo "$RESULT" | wc -c | tr -d ' ')
  echo "[W2 Py-Debug]    ${CHARS} chars in $((W_END - W_START))s"
) &

# Worker 3: Go deadlock debug
(
  W_START=$(date +%s)
  RESULT=$(curl -s --max-time 180 -X POST "$WORKER_URL/v1/chat/completions" \
    -H "Content-Type: application/json" \
    -d "$(jq -n --arg p "$PROMPT_3" '{"model":"qwen-npu","messages":[{"role":"user","content":$p}]}')")
  W_END=$(date +%s)
  echo "$RESULT" > "$LOG_DIR/ctx_worker3_go_debug.json"
  CHARS=$(echo "$RESULT" | wc -c | tr -d ' ')
  echo "[W3 Go-Debug]    ${CHARS} chars in $((W_END - W_START))s"
) &

wait
END=$(date +%s)

echo ""
echo "============================================"
echo " RESULTS"
echo "============================================"
echo "  Total wall-clock: $((END - START))s for 3 workers"
echo ""

for i in 1 2 3; do
  LANG=("C-Debug" "Py-Debug" "Go-Debug")
  FILE=("ctx_worker1_c_debug" "ctx_worker2_python_debug" "ctx_worker3_go_debug")
  if [ -f "$LOG_DIR/${FILE[$((i-1))]}.json" ]; then
    SIZE=$(wc -c < "$LOG_DIR/${FILE[$((i-1))]}.json" | tr -d ' ')
    echo "  Worker $i (${LANG[$((i-1))]}): ${SIZE} bytes response"
  else
    echo "  Worker $i: NO OUTPUT (possible timeout or crash)"
  fi
done

echo ""
echo "  Vapor server logs (last 10):"
tail -10 "$LOG_DIR/ctx_test_server.log"

# Cleanup
echo ""
echo "[CLEANUP] Shutting down server..."
kill $VAPOR_PID 2>/dev/null || true
echo "[DONE]"

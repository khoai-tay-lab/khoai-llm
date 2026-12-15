# khoai-llm

A C++20 local Q4_0 inference library with a 64-byte aligned static arena, AVX2/FMA or AArch64 NEON kernels, a Metaspace BPE tokenizer, and memory-mapped graph retrieval. The library contains no application-specific prompts or knowledge.

## Using this Template

Clone this repository as the starting point for an offline-first application. Keep the
`khoaillm` library and its C ABI as the reusable inference layer; put application
prompts, knowledge, and integration code in the downstream project.

```sh
git clone <repository-url> khoai-cmd
cd khoai-cmd
python3 scripts/init_project.py --name khoai-cmd
# Add --clean-samples to remove the bundled JSONL and graph examples.
```

Install the Python 3.12 dependencies from `trainer/pyproject.toml` with Poetry, then
run the complete local sanity flow. It builds the library, prepares the bundled
corpus, trains a short `dev` model, exports matching KHOA and KVOC files, compiles
the sample KGRP graph, and queries the CLI. Generated artifacts stay in a temporary
directory. The default run uses 30 training steps.

```sh
poetry -C trainer install --no-root
KHOAI_PYTHON="$(poetry -C trainer env info --path)/bin/python" scripts/demo_end_to_end.sh
```

For a native application, build and install the library, then use the installed
header and `pkg-config` metadata:

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$HOME/.local"
cmake --build build -j
cmake --install build
PKG_CONFIG_PATH="$HOME/.local/lib/pkgconfig" pkg-config --cflags --libs khoaillm
```

The C ABI is declared in [`include/khoai_llm.h`](include/khoai_llm.h); call
`khoai_version()` for the library version. C++, Python `ctypes`, and Go `cgo`
integration examples are in [`examples/app_integration`](examples/app_integration).
The exact file layouts are in [`docs/BINARY_FORMAT.md`](docs/BINARY_FORMAT.md).

## Build

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j
ctest --test-dir build --output-on-failure
```

This produces `build/libkhoaillm.so` and `build/khoai_query`. The reference CLI takes a matching Q4_0 model and vocabulary, a `.kgraph` file, and a query:

```sh
build/khoai_query data/model/khoai_mid.bin data/model/vocab.bin data/graph.kgraph "show repository changes" "You are a concise assistant."
```

On x86, AVX2/FMA is enabled by default when the compiler supports it; use `-DKHOAI_ENABLE_AVX2=OFF` for a scalar build on older CPUs. AArch64 builds use NEON.

The CLI calls `khoai_reset_session()` before its query and prints peak RSS. The default arena is 420 MiB; callers can pass a different size to `khoai_engine_create()`. The total RSS also includes mapped graph pages, vocabulary, runtime, and thread stacks. The 450–500 MiB target therefore depends on the model dimensions, graph size, and host thread settings. Model and vocabulary sizes must match.

## C ABI

Include [`include/khoai_llm.h`](include/khoai_llm.h) and link `-lkhoaillm`. Create an engine, load the model and vocabulary, optionally load the graph, set a system prompt, call `khoai_query()`, and free the engine. API calls return zero on success and `-1` on failure; the output is a caller-owned, NUL-terminated buffer. The generation config controls token limit, temperature (`0` for greedy), top-p, repetition penalty, stop IDs, BM25 seed count and score, hop limit, context node limit, and allowed edge types. A null config uses the defaults listed in the header.

`khoai_reset_session()` invalidates all KV entries. A query evaluates the system prompt prefix once and calls `keep_prefix_kv_cache(prefix_tokens)` after generation; later queries reuse those evaluated prefix tokens. Setting a new system prompt invalidates the prefix. In C++, `KhoaiTransformer::reset_kv_cache()` and `keep_prefix_kv_cache(size_t)` provide the same control explicitly. A reset changes cache validity; stale bytes are never attended to.

Generation and Q4_0 matrix-vector multiplication use preallocated buffers. Tokenization and retrieval allocate before the generation loop. The API is synchronous and an engine instance should be used by one thread at a time. Retrieved graph context is clipped to the model's sequence capacity so the full user query fits.

## Graph format and retrieval

Input JSON contains `nodes` with `node_id`, `node_type`, `label`, `content`, and `edges` with `from`, `to`, `edge_type`, `weight`. All edges are directed. See [`tests/graph.json`](tests/graph.json) for a small example.

```sh
python3 trainer/data/graph_editor/graph_tool.py compile tests/graph.json data/graph.kgraph
python3 trainer/data/graph_editor/graph_tool.py inspect data/graph.kgraph
scripts/run_graph_editor.sh
```

The `.kgraph` KGRP v1 file has a 56-byte little-endian header, fixed node records, a 64-bit CSR offset array, fixed directed edge records, and a NUL-terminated UTF-8 string table. The C++ reader validates bounds before mapping records. BM25 ranks node labels and content after Vietnamese UTF-8 folding, filters by `min_score`, then expands from the top seeds with a bounded weighted traversal. The traversal serializes node IDs, types, labels, content, and directed relationships into prompt context.

## Training and export

Provide one or more JSONL files with objects containing `system`, `context`, `user`, and `assistant` strings. `system` and `context` may be empty. For example:

```json
{"system":"Answer concisely.","context":"git status shows working tree changes.","user":"How do I inspect changes?","assistant":"Run git status."}
```

```sh
python3 trainer/data/prepare_corpus.py instructions.jsonl --profile dev
python3 trainer/train.py --profile dev --mode sft --steps 1500
# or: python3 trainer/train.py --data instructions.jsonl --profile dev --mode sft --steps 1500
```

The preparation step trains Metaspace BPE, exports `vocab.bin`, and writes generic pretraining and SFT token arrays. Training exports a matching Q4_0 model. Rebuild the vocabulary whenever training data or tokenizer settings change; existing model files with a different vocabulary size cannot be paired with it.

## Emend error reporting

Copy `.env.example` to `.env` in the repository root and replace `<ingest key>` with the project's actual ingest key. Keep `.env` private. `EMEND_INGEST_URL` and `EMEND_INGEST_KEY` can also be set as process environment variables; environment values take precedence over `.env`. Optional `APP_ENV` and `APP_RELEASE` values are included in reports. Reporting is disabled when either ingest value is missing.

The Python training, corpus, tokenizer, graph compiler, and graph editor entry points report uncaught exceptions. The C++ library reports engine creation, model and graph loading, and query exceptions at the C ABI boundary. Reports include repository-relative source paths where possible. Python sends uncaught errors before process exit, while C++ sends synchronously with a five-second timeout. A reporting failure never changes the original program result.

C++ reporting requires libcurl development headers and library. CMake enables it automatically when they are found; the configure output says when they are missing. Install the development package for your platform (for example, `libcurl4-openssl-dev` on Debian or Ubuntu), then reconfigure and rebuild. Set `-DKHOAI_ENABLE_EMEND=OFF` to omit reporting explicitly.

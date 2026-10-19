# Local model review and download tool

Reviewed 19 October 2026. Scope: inference, installation/model selection, dashboard configuration, API exposure, and chat storage. This is a focused source review, not a complete security audit or hardware benchmark.

## Recommendation

Keep **Ollama** for this version of Robolog. It is already the analyzer's inference backend, manages model downloads and caching, and exposes streaming download progress over HTTP. Its runtime is [MIT licensed](https://github.com/ollama/ollama/blob/main/LICENSE); model licenses must be checked separately. There is no need to build an inference engine or model-file downloader.

The [provided awesome-mobile-llm collection](https://github.com/stevelaskaridis/awesome-mobile-llm#infrastructure--deployment-of-llms-on-device) distinguishes embedded inference from local network model serving. Robolog currently belongs to the latter category: Fluent Bit and the analyzer run continuously on a server; the dashboard is a client of that server.

| Target | Choice | Consequence for Robolog |
| --- | --- | --- |
| Existing server, edge computer, or desktop | [Ollama](https://github.com/ollama/ollama) | Preserve the current API and use the download tool below. Models reside on the Ollama machine. |
| Native Android/iOS app | [LiteRT-LM](https://github.com/google-ai-edge/LiteRT-LM) and [AI Edge Gallery](https://github.com/google-ai-edge/gallery) as a reference | Appropriate direction for an actual mobile client; requires native application work and runtime-specific model artifacts. |
| Browser-local dashboard assistant | [WebLLM](https://github.com/mlc-ai/web-llm) | WebGPU inference and browser model caching. Requires compatible compiled models and device/browser checks. Gemma 4 compatibility is not established by this review. |

Browser or mobile inference would move interactive questions onto the user's device. Unattended log monitoring still needs a continuously running collector and analyzer; a closed browser cannot provide that service. Downloading through Robolog's server API does not put a model on a remote user's phone.

## Findings

1. **P1 — Network clients can change inference configuration and webhook destinations without authentication.** `analyzer/analyzer.js:436` initializes Express without authentication, `/set-webhook` at line 642 accepts arbitrary strings, and `/config` at line 875 accepts model changes. `docker-compose.yml:55` and `:93` publish Ollama and the analyzer on all host interfaces. This permits unauthorized inference workload/configuration changes wherever network access is available; a changed webhook can send log summaries to an attacker-controlled destination or cause server-side requests. Add authentication/authorization to administration and inference routes, validate webhook destinations, and remove unnecessary published backend ports or bind them to loopback. Apply origin/CSRF protection appropriate to the chosen authentication. A dashboard download endpoint should follow that protection.

2. **P1 — Chat identifiers allow filesystem traversal.** `app/src/app/api/chat/route.ts:28` and `:71` interpolate the user-supplied `reportId` into a filesystem path without validating that the resolved path stays under `CHAT_DIR`. A value such as `../other` reaches JSON files outside the chat directory; POST can overwrite a reachable file with a chat array. Validate identifiers against the actual identifier format, verify path containment, enforce authorization, and serialize/atomically persist writes to prevent concurrent updates losing messages.

3. **P1 — Enabling streaming breaks analysis response parsing.** `analyzer/analyzer.js:1263` forwards the streaming setting but `:1321` always calls `res.json()`. Ollama's streaming generation returns multiple JSON records, so normal streamed output fails parsing and becomes `null`, triggering failed analyses/retries. Keep `stream: false` until the analyzer consumes NDJSON and concatenates response chunks. Add a regression test with at least two records and an error record. See [Ollama's generation protocol](https://github.com/ollama/ollama/blob/main/docs/api.md#generate-a-completion).

4. **P2 — “Saved” model selection disappears after restart.** `/config` assigns `global.MODEL` at `analyzer/analyzer.js:882`; startup reads `MODEL_NAME` at line 13. Nothing persists the dashboard change, and Compose hardcodes the old default at `docker-compose.yml:96`. Persist validated configuration atomically or clearly describe runtime-only settings; use one configuration source for deployment and dashboard. `/test-model` also falls back to the startup constant rather than the runtime selection when no model is provided.

5. **P2 — Default stop strings can truncate the requested report format.** `analyzer/analyzer.js:1302` defaults to `---` and `###`, while the prompt requests formatted Markdown reports. Models commonly produce these separators/headings, stopping useful analysis early. Remove broad Markdown stop strings and rely on the model's end-of-turn handling and an output limit; validate with representative logs.

6. **P2 — Model choice is disconnected from available resources.** The dashboard only wraps `/api/tags` (`analyzer/analyzer.js:860`, `app/src/app/config/page.tsx:110`), which lists already-installed models. Native installation offers a fixed model list. Compose limits Ollama to `8G` (`docker-compose.yml:50`), independently of the selected model. Weight size, context/KV cache, working memory, and other services must all be considered. Use explicit model budgets and validate inference before switching production analysis.

The existing queue, bounded report history, configurable Ollama URL, and persistent Docker model volume are useful foundations. Keep those while addressing the defects above. The new tool does not modify these existing routes or introduce another administration endpoint.

## Download tool

`scripts/model-manager.mjs` uses Node 20+ built-ins and Ollama's existing API. No npm installation is needed. Ollama must already be running and support the requested model.

```sh
# Inspect choices without contacting Ollama
node scripts/model-manager.mjs list

# Find a candidate without downloading
node scripts/model-manager.mjs recommend --memory-gib 8 --disk-gib 10

# Download the candidate, or select an explicit catalogue model
node scripts/model-manager.mjs pull auto --memory-gib 8 --disk-gib 10
node scripts/model-manager.mjs pull gemma4:e2b --memory-gib 8 --disk-gib 10
```

Use budgets available **for the model on the target Ollama machine**, after reserving capacity for the OS, Robolog, and other workloads. These are explicit operator inputs, not automatically detected hardware. For a separate Ollama container, use its limits and available model-volume storage, not the host's advertised RAM. In particular, the current Compose `8G` limit is about 7.45 GiB, before overhead; do not assume it provides an 8 GiB model budget.

| Model | Memory planning budget | Free disk planning budget |
| --- | ---: | ---: |
| `llama3.2:1b` | 3 GiB | 3 GiB |
| `gemma4:e2b` | 8 GiB | 10 GiB |
| `gemma4:e4b` | 12 GiB | 12 GiB |
| `gemma4:12b` | 16 GiB | 16 GiB |

These are conservative project planning estimates for short text workloads, **not published minimum requirements or measured guarantees**. They do not detect GPU/VRAM, available disk, quantization changes, or context-dependent memory. `auto` chooses the largest catalogue entry that fits both inputs; this is a capacity heuristic, not a quality ranking established by benchmarks. The small Llama entry is a fallback whose log-analysis quality needs evaluation.

[Google identifies Gemma 4 E2B/E4B as edge-oriented models](https://ai.google.dev/gemma/docs/core). [Ollama publishes the exact Gemma 4 tags](https://ollama.com/library/gemma4). Effective parameter counts do not equal total resident parameters. Tags may change upstream; inspect the actual download and revalidate estimates when updating the catalogue. Review each model's license before use. Cloud tags and arbitrary model URLs are excluded from the tool's catalogue.

Downloads stream progress through `/api/pull`. Ollama handles caching, digest verification, and reuse of downloaded layers; see its [pull API](https://github.com/ollama/ollama/blob/main/docs/api.md#pull-a-model). The manager handles split UTF-8/JSON records, HTTP errors, errors carried inside successful HTTP responses, incomplete downloads, Ctrl+C, and a one-hour request timeout. Cancellation ends this request; other clients may still be downloading the same model. Rerun the command to retry. Successful download does not establish inference compatibility or quality.

### Native and Docker targets

By default the tool targets `http://127.0.0.1:11434`. `--url` takes precedence over `OLLAMA_URL`. Set either to the **same Ollama instance the analyzer uses**. An explicitly configured remote origin means download and storage occur remotely; only configure trusted servers.

With the current Compose port mapping, run the tool from the Docker host:

```sh
node scripts/model-manager.mjs pull gemma4:e2b --memory-gib 8 --disk-gib 10 --url http://127.0.0.1:11434
```

First allocate sufficient resources to the Ollama container; the example budget exceeds the existing container limit. Models go to the existing `ollama` Docker volume. If the published port is removed as recommended, use Ollama's built-in CLI inside the container (`docker compose exec ollama ollama pull gemma4:e2b`) or run this tool on the internal network. The tool does not change firewall rules or publish ports.

### Activate and validate

After downloading, refresh the dashboard Configuration page and select the installed model. That selection currently lasts until the analyzer restarts. For persistence, update `MODEL_NAME` in the actual analyzer deployment configuration: for Docker this is currently `docker-compose.yml`, not merely `.env`; for native installation it is the environment configuration loaded by the analyzer service. Restart/recreate the analyzer to apply deployment changes.

Keep streaming disabled because of finding 3. Run the dashboard model test and analyze representative logs; check memory pressure, latency, complete report output, and missed/incorrect findings before production use. The tool deliberately leaves activation to the operator so an unattended monitoring workload is not changed by a download.

## Validation performed

`node --test test/model-manager.test.mjs` passes six tests covering budget selection, invalid inputs/cloud exclusion, URL validation, fragmented progress records, failure cases, and a real local HTTP fixture testing the request contract and cancellation during streaming. The recommendation CLI was also run directly. No model weights were downloaded, no real Ollama inference or hardware benchmark was performed, and no production service was changed.

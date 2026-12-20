# PR 5 — event-driven local feedback, revision practice and safe visualizations

PR 5 completes the five-PR optional learning module (`T-025`). It adds human-triggered local observations and read-only snapshot diffs, cross-project retrieval practice, selective Mermaid/HTML concept visualizations, and session-local token/latency accounting — with zero background inference, zero per-keystroke calls, zero arbitrary shell execution, and zero footprint in normal repos or sessions.

## Human-triggered feedback adapters

- **Observation inbox (`tutor/observer.py`)**: Run `learn.py capture` in your own terminal to store a bounded (`12 KiB`) regular file (e.g., saved test/compiler output or diagnostics) into `observations-<id>-<mode>.json` under `registry.lock` with CAS revisions. Nothing is sent automatically; in chat, run `:observations` to inspect pending items and `:review [OBS_ID]` (with `YES` confirmation) to share an observation as untrusted data for conceptual feedback. Failed provider calls leave the observation unconsumed so you can retry.
- **Read-only local snapshot diff (`:diff SOURCE_ID`)**: Compares an attached local snapshot (`S1`) against the current file on disk via `SourceReader` using pure-Python `difflib.unified_diff` (zero subprocesses). After `YES` confirmation, refreshes `S1`'s snapshot to match disk, drops any other stale local sources, and asks the tutor for conceptual guidance without solutions or patches.

## Cross-project retrieval practice (`tutor/revision.py`)

Run `learn.py revise [FOLDER]` or in-chat `:revise [CONCEPT_ID]`. Concepts from the centralized personal concept graph and evidence ledgers are prioritized in strict, transparent order:

1. `stale` — underlying local source changed or repo was removed/replaced since last verified check
2. `gap` — recent incorrect/skipped attempt or open misconception
3. `emerging` — initial or unevaluated attempt
4. `demonstrated` — oldest verified timestamp first (spaced retrieval refresh)
5. `unassessed` — present in the concept graph (coverage only), never assessed

## Selective safe visualizations (`tutor/visualize.py`)

- **Mermaid (`:visualize [QUERY]` or `learn.py visualize [QUERY]`)**: Renders matching concepts, joint-premise chains (`requires` | `implies`) and derived mastery badges right in the terminal.
- **Standalone HTML (`learn.py visualize --format html --out PATH [--folder FOLDER] [QUERY]`)**: Writes a self-contained, zero-network, strictly escaped (`html.escape` + `<`/`>` JSON Unicode escaping) concept & revision explorer to a new `0600` file outside the state directory and outside every enrolled repo. Pending MCQ `answer_index` values are never read or included, and `--folder` filters the graph to that enrollment's provenance only.

## Token usage & answer-leakage checks

- `:usage` prints session-local API call count, input/output tokens (from provider `usage` metadata), and cumulative latency in milliseconds.
- Protocol validation rejects code fences (` ``` `, `~~~`), `*** Begin Patch`, `diff --git`, and unified diff headers (`--- a/` + `+++ b/`) across tutor text, evidence notes, misconceptions, and concept statements.

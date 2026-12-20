# PR 3 — learn by building and master an existing repo

The human launches an enrolled `learn` or `learn-repo` folder with the [optional tutor runtime](RUNTIME.agentk.md). The host remains tool-free. Normal installation, workspace hooks and normal sessions do not read, create or install module state.

## Example — DNS learning project

Start with a goal such as “Build my own DNS server in Rust.” The tutor probes existing network and Rust knowledge, then proposes a short prerequisite curriculum. A structured teaching plan has up to 12 remaining milestones, typically UDP sockets, byte order, DNS fields, parsing and response serialization. The human writes code and runs tests. The tutor asks guiding questions, explains concepts and assesses reasoning. `:advance` marks the current task complete only after the human confirms; this is task progress, not proof of mastery. When the tutor proposes a revised plan, it replaces the remaining milestones and preserves the completed prefix.

Attach an exercise description or implementation excerpt, or use public references:

```text
:url https://www.rfc-editor.org/rfc/rfc1035.txt
:url https://github.com/amosblomqvist/learnharness
:url https://github.com/amosblomqvist/learnharness/blob/main/docs/architecture.md 1:60
:read "src/dns parser.rs" 1:80
:status
:advance
:quit
```

Line ranges are inclusive physical LF/CRLF lines; Unicode separators within a source line do not shift citations. A default reference selects complete lines up to 16 KiB, and the host shows its actual range. For GitHub repository links, the host selects the public README; `blob` links map to raw text. Raw links with a commit hash give stable upstream revisions. A public web snapshot has a capture time and content digest; it is not automatically refreshed. For other exercise sites requiring sign-in, authenticated documents or PDFs, save an authorized text excerpt locally and select it. No HTML or PDF execution, repository cloning or credential forwarding occurs.

## Example — repo mastery

Start with a goal such as “Understand the worker service architecture and failure behavior.” Choose a learning doc, code, tests or a map from the enrolled folder. The model must distinguish conceptual teaching from repository claims, and request source evidence if missing. Compare the actual underlying implementation against a potentially stale learning doc:

```text
:read AGENTS.md
:compare learning_docs/worker.agentk.md src/worker.py
:read tests/test_worker.py 1:80
:status
```

The host explicitly confirms the selected files, sends only bounded excerpts as untrusted source data, requires citations to both sources in a comparison, and checks each reported source ID and line falls within the attached excerpt. Citations show the source identifier and excerpt line. `:status` maps identifiers to actual paths/URLs. This establishes that a cited excerpt was present, not that a model's interpretation is necessarily correct; the tutor must explain agreements, discrepancies and unknowns, then ask the learner to reason about the behavior. The learner's explanation and practice determine mastery later. No code or repository documentation is modified by the host.

`:drop S1` removes a source and clears the related conversation context. `:skip` skips a pending MCQ. Source changes are checked before each human turn and when resuming: current local file digests are verified and changed/inaccessible local excerpts are removed without transmitting their new contents. The prior conversation and pending assessment are cleared when a previously approved source changes. Any learner input entered against that obsolete conversation (an MCQ choice, a free-recall answer or a follow-up) is discarded before any model call; re-enter it after reattaching. On resume the selected text is cross-checked against the current local source as well as its version digest. Reattach the changed file explicitly before relying on it. Completed task counts remain self-reported history, not mastery of changed code. Web references have no automatic revalidation or request; they remain historical snapshots until the human selects them again.

## Network and source boundary

The learner, never the model, selects a source and confirms read/send. Allow only public HTTPS on port 443, no credentials, proxies or redirects. Resolve all DNS answers once, reject private/local/multicast/reserved/transition addresses, connect only to a validated numeric address, and verify the original hostname with TLS. Bound downloads to 512 KiB and attached excerpts to 16 KiB, maximum eight sources and 40 KiB serialized source context. Text and HTML are decoded only; HTML visible text has excerpt line numbers (not raw HTML file lines). No model callbacks, auto-link following, shell, executable rendering, or arbitrary file writes. Human-selected local reads still reject symlinks, hardlinks, Git internals, traversal and nonregular files, and use pinned directory descriptors. For long local files, the host reads at most 512 KiB then selects the human's range. No raw repository scanning.

## Session resume and data isolation

Starting a session asks the human to confirm provider sharing and local checkpoint persistence. The registry contains a stable enrollment identifier (legacy PR 2 records derive an identifier until their next explicit update; new enrollments get a new random ID). Private JSON checkpoints are named by enrollment identifier and pinned mode under the same external user-only state directory. They retain the goal, remaining/completed tasks, approved source excerpts and digests, bounded chat history, and private pending question state. A separate normal session reads none of this data. `start` loads the previous workflow and displays progress; mode switches use separate checkpoints; removal and re-enrollment create a new identity. Existing admitted sessions remain pinned. Previous private checkpoints are retained for local inspection; explicit export/deletion and mastery evidence are PR 4. Do not manually edit checkpoint files during active sessions.

Loads validate schema, bounds, source digests, history roles and pending assessment. Only the trusted host can write a typed snapshot. A compare-and-swap revision under the existing registry lock rejects concurrent stale writes; an atomic file replacement publishes a complete checkpoint. Failed/malformed provider responses do not advance chat or curriculum. A checkpoint write failure stops the live session so it cannot continue on unsaved divergent state. User-selected source attachments are saved even if the requested model review fails, enabling retry. Checkpoint storage is local and private, not encrypted. Stored excerpts and messages may contain learner-provided material. A resumed provider receives previously approved context only after explicit start confirmation. Do not attach credentials or sensitive material.

## Validation and limitations

Offline scripted-provider tests exercise the DNS curriculum, RFC-style excerpt, citations, pending MCQ resume, complex repo doc/code comparison and stale-source invalidation, registry legacy records, separate mode checkpoints and same-mode conflicts, bounded reference budgets, network denials, redirect and HTML behavior. Live host fetches retrieved RFC 1035 (122,549 bytes), the LearnHarness public README (6,994 bytes), and GitHub architecture file (49,223 bytes). These public fetches used the production HTTPS reader and no provider API. No live model API credentials are available on this machine, so pedagogical quality and real API compatibility remain unverified. Source evidence and task completion are distinct from personal knowledge graph, durable mastery and revision scheduling, which follow in PRs 4–5.

Run `python3 -B -m unittest discover -s learning/tests -v` and [VERIFY](VERIFY.agentk.md) for bounded state-machine checks.

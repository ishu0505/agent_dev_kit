# PR 4 — learning evidence and personal concept graph

PR 4 adds traceable per-enrollment learning evidence, a centralized personal cross-project concept graph, source-digest freshness checks, bounded read-only memory retrieval, and explicit opt-in export and deletion. Normal installations, hooks, skills and normal sessions remain untouched.

## Centralized state directory

All tutor data lives outside every enrolled project under a private user-only (`0700`) directory:

- Default: `~/.local/state/agent-kit-learning/`
- Override: `--state-dir PATH` or `AGENT_KIT_LEARNING_DIR=PATH`

The same non-overlap guard applies: the state directory cannot overlap any enrolled folder, and normal sessions never read or discover it.

| File | Scope | What |
|---|---|---|
| `enrollments.json` | Global | Enrolled folder roots, modes, filesystem identities, random IDs |
| `session-<id>-<mode>.json` | Per enrollment + mode | Resumable workflow checkpoints (PR 3) |
| `evidence-<id>-<mode>.json` | Per enrollment + mode | Traceable dated assessment events, confidence, misconceptions, source digests |
| `concept-graph.json` | Centralized cross-repo | Personal concept definitions, aliases, joint-premise chains and provenance |

## Separation of coverage vs. mastery evidence

Inspired by LearnHarness's data model (independently implemented in Python 3.9+ standard library):

- **Personal concept graph (`concept-graph.json`) is coverage, not mastery.** First assertion defines a concept's `name`, `statement` and `created_at`; later encounters across any enrolled repo union `aliases` and `provenance` without overwriting identity. Reasoning and prerequisite chains keep joint premises grouped (`premises` + `conclusion` + `relation` in `requires` | `implies`) and reject missing endpoints.
- **Evidence ledger (`evidence-<id>-<mode>.json`) holds dated learner attempts.** The host owns factual fields (`event_id`, UTC `timestamp`, `kind`, host-verified `outcome`, optional `confidence` where `None` ≠ `0`, learner response, and local/web source digests). Model-authored observations (`misconceptions`, `assessment_note`) are strictly validated and bounded.
- **Derived mastery view (read-only, never stored as an arbitrary percentage):**
  - `unassessed`: present in the concept graph only.
  - `stale`: latest assessment references a local source whose SHA-256 digest changed on disk (historical evidence is preserved, never silently deleted).
  - `gap`: latest assessment was `incorrect`, `skipped`, or recorded open misconceptions.
  - `demonstrated`: at least two fresh verified positive assessments (`correct` MCQ, or `recall`/`explain` explicitly evaluated with a non-empty `assessment_note` and no misconceptions).
  - `emerging`: initial or unevaluated attempt.
  - Milestone completions (`:advance`) are logged for history and ignored by mastery derivation.

## Human commands

```sh
python3 -B learning/learn.py [--state-dir PATH] evidence /path/to/repo
python3 -B learning/learn.py [--state-dir PATH] graph [QUERY]
python3 -B learning/learn.py [--state-dir PATH] export --out /path/to/backup.json [--folder /path/to/repo]
python3 -B learning/learn.py [--state-dir PATH] delete-data /path/to/repo
python3 -B learning/learn.py [--state-dir PATH] delete-data --orphans
python3 -B learning/learn.py [--state-dir PATH] delete-data --graph
python3 -B learning/learn.py [--state-dir PATH] unenroll --purge /path/to/repo
```

In-chat commands: `:evidence`, `:graph [QUERY]`, `:confidence 0-100`, and optional inline MCQ confidence (`2 80` or `2 80%`).

## Security and data boundaries

- **Bounded writer:** all JSON reads reject symlinks, hard links, oversized files, and non-standard JSON constants (`NaN`/`Infinity`). Writes serialize under `registry.lock` with compare-and-swap revisions and atomic replacement. Evidence ledgers trim oldest events when `MAX_EVENTS` (500) or `MAX_EVIDENCE_BYTES` (512 KiB) is reached.
- **Export safety:** `export` requires `YES` confirmation, writes a new `0600` file (`O_CREAT | O_EXCL | O_NOFOLLOW`), rejects paths overlapping the state directory or any enrolled folder, strips private pending MCQ `answer_index`, filters `concept_graph` provenance on `--folder` exports, and fails loudly on corrupt state.
- **Deletion:** `unenroll` keeps saved data by default (cleanable via `delete-data --orphans`); `unenroll --purge` and `delete-data FOLDER` work even if the enrolled directory was already removed from disk.

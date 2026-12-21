# Learning application

Optional human-operated tutor. Normal kit installation, hooks, skills and workspaces must never load or copy this module.

| Path | What |
|---|---|
| `learn.py` | Explicit terminal entry point; POSIX platform check |
| `tutor/enrollment.py` | Private external registry, locked updates and immutable enrollment |
| `tutor/notes.py` | Beside-mode study note writer (`O_NOFOLLOW`), local git exclude helper, and brief loader |
| `tutor/sources.py` | Pinned directory descriptor and bounded read-only source selection (prioritizes brief on `:bootstrap`) |
| `tutor/references.py` | Source snapshots, HTML-to-clean-text cleaner, and bounded public HTTPS fetch with pinned public addresses |
| `tutor/workflow.py` | Curriculum, source catalog, freshness and resumable learning state |
| `tutor/checkpoint.py` | Enrollment-scoped checkpoint revisions and compare-and-swap saves |
| `tutor/evidence.py` | Traceable per-enrollment evidence ledger, freshness checks and derived mastery |
| `tutor/graph.py` | Centralized personal cross-project concept graph and joint-premise chains |
| `tutor/observer.py` | Human-triggered observation inbox and pure-Python read-only snapshot diffs |
| `tutor/revision.py` | Evidence-backed cross-project retrieval-practice queue |
| `tutor/visualize.py` | Safe read-only Mermaid and standalone HTML concept visualizations |
| `tutor/data_ops.py` | Opt-in redacted JSON export and explicit enrollment/orphan/graph deletion |
| `tutor/storage.py` | Bounded private JSON state with atomic replacement and strict JSON parsing |
| `tutor/provider.py` | Fixed-endpoint APIs and isolated CLI adapters (`claude-cli`, `codex-cli`, `agy-cli`) |
| `tutor/ui.py` | Clean terminal banners (`PAIR-BUILD` / `LEARN-REPO`), wrapped turn cards, note-draft cues and `:help` |
| `tutor/session.py` | Adaptive prompt, validated teaching/assessment/note-draft responses and private MCQ key |
| `tutor/cli.py` | Human enrollment (`pair-build`, `learn-repo`, legacy `learn`), `:paste`, `:note`, `:save-note`, `:load-brief`, list, reset, mode, start, `--state-dir`, evidence/graph/capture/revise/visualize/export/delete |
| `tests/` | Offline capability, admission, workflow, evidence/graph, feedback/revision and trace tests |
| `VERIFY.agentk.md` | Bounded admission, checkpoint, evidence, concept-graph and observation verification |
| `FEEDBACK.agentk.md` | Human-triggered feedback adapters, revision practice, safe visuals and usage |
| `EVIDENCE.agentk.md` | Evidence ledger, personal concept graph, freshness, export and deletion |
| `WORKFLOWS.agentk.md` | Project and repository workflows, source citations, checkpoint scope |
| `RUNTIME.agentk.md` | User commands, security scope, provider usage and verification |
| `START-HERE.agentk.md` | Task handoff and planning links |
| `HOW-TO-USE.agentk.md` | Step-by-step user guide for `pair-build` (`learn` alias), `learn-repo`, study docs, models and commands |
| `PROGRESS.agentk.md` | Current PR status and evidence |
| `probe-codex-sandbox.sh` | PR 1 subprocess feasibility fixture |
| `test-probe-codex-sandbox.sh` | Regression for inherited Git context |

## Invariants

- No module artifacts or registry discovery in normal installs or normal sessions. Never add a learning skill to `templates/skills/`.
- The model has text-only network access through a host request. Do not expose shell, file-write, delegation, arbitrary network or mode-change callbacks.
- Only human input to the terminal loop can select sources; model output is validated data and never interpreted as a command.
- Enrollment state is external to project roots. Mode and root identity are pinned at launch. Deny corrupt policy, overlap and unsupported runtime paths.
- Beside-mode study notes are written only after explicit human confirmation (`:save-note`), use `O_NOFOLLOW` directory descriptors to prevent symlink escapes, and append the local study folder to git info exclude (never editing `.gitignore`).
- Checkpoints, evidence ledgers and the centralized concept graph use locked compare-and-swap revisions and atomic replacement; no lost updates across concurrent sessions. Only human commands attach or remove references, complete milestones, export or delete data.
- Presence in the personal concept graph is coverage only, never proof of mastery; host-owned assessment evidence and local source freshness drive derived status.
- Keep MCQ answers private, validate response kinds and distinguish instructional behavior from technical capability isolation.
- Use Python 3.9+ standard library only within this optional application. Run `python3 -B -m unittest discover -s learning/tests -v` from the kit root.

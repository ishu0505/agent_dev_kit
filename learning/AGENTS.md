# Learning application

Optional human-operated tutor. Normal kit installation, hooks, skills and workspaces must never load or copy this module.

| Path | What |
|---|---|
| `learn.py` | Explicit terminal entry point; POSIX platform check |
| `tutor/enrollment.py` | Private external registry, locked updates and immutable enrollment |
| `tutor/sources.py` | Pinned directory descriptor and bounded read-only source selection |
| `tutor/references.py` | Source snapshots, bounded public HTTPS fetch with pinned public addresses |
| `tutor/workflow.py` | Curriculum, source catalog, freshness and resumable learning state |
| `tutor/checkpoint.py` | Enrollment-scoped checkpoint revisions and compare-and-swap saves |
| `tutor/storage.py` | Bounded private JSON state with atomic replacement |
| `tutor/provider.py` | Fixed-endpoint model APIs, no tools, no executable responses |
| `tutor/session.py` | Adaptive prompt, validated teaching/assessment responses and private MCQ key |
| `tutor/cli.py` | Human enrollment, mode, start and explicit source selection |
| `tests/` | Offline capability, admission and learning protocol tests |
| `VERIFY.agentk.md` | Bounded admission verification and mutation evidence |
| `WORKFLOWS.agentk.md` | Project and repository workflows, source citations, checkpoint scope |
| `RUNTIME.agentk.md` | User commands, security scope, provider usage and verification |
| `START-HERE.agentk.md` | Task handoff and planning links |
| `PROGRESS.agentk.md` | Current PR status and evidence |
| `probe-codex-sandbox.sh` | PR 1 subprocess feasibility fixture |
| `test-probe-codex-sandbox.sh` | Regression for inherited Git context |

## Invariants

- No module artifacts or registry discovery in normal installs or normal sessions. Never add a learning skill to `templates/skills/`.
- The model has text-only network access through a host request. Do not expose shell, file-write, delegation, arbitrary network or mode-change callbacks.
- Only human input to the terminal loop can select sources; model output is validated data and never interpreted as a command.
- Enrollment state is external to project roots. Mode and root identity are pinned at launch. Deny corrupt policy, overlap and unsupported runtime paths.
- Checkpoints are scoped to the physical enrollment identifier and immutable admission mode; no lost updates across concurrent sessions. Only human commands attach or remove references and complete milestones.
- Keep MCQ answers private, validate response kinds and distinguish instructional behavior from technical capability isolation.
- Use Python 3.9+ standard library only within this optional application. Run `python3 -B -m unittest discover -s learning/tests -v` from the kit root.

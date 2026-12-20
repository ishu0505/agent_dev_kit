# PR 2 — managed tutor runtime

The optional application adds no payload to `install.sh`, global skill installation or workspace tooling. It uses the already-required Python 3.9+ standard library and a separate host on POSIX systems with directory-descriptor support. Normal repo sessions use their original tools and config. LearnHarness's adaptive probing, planning, teaching and assessment concepts inform an independently written prompt; no upstream implementation or prompt code is imported.

## Human-operated usage

From your own terminal, with the kit checkout path available:

```sh
python3 -B /path/to/agent_dev_kit/learning/learn.py enroll learn /path/to/practice-project
python3 -B /path/to/agent_dev_kit/learning/learn.py enroll learn-repo /path/to/existing-repo
python3 -B /path/to/agent_dev_kit/learning/learn.py status /path/to/existing-repo
python3 -B /path/to/agent_dev_kit/learning/learn.py start /path/to/existing-repo --provider claude-cli
python3 -B /path/to/agent_dev_kit/learning/learn.py start /path/to/existing-repo --provider anthropic --model YOUR_MODEL_ID
```

`--provider claude-cli` uses your existing Claude Code CLI subscription (no API key needed; `--model` is optional). It runs `claude -p --restricted --tools '' --strict-mcp-config --permission-mode dontAsk --no-session-persistence --setting-sources '' --output-format stream-json --verbose` inside an empty `0700` disposable temp directory with a strict environment allowlist (stripping API keys, proxies, hooks and Git variables), passes the transcript via `stdin`, verifies `tools == []`, `mcp_servers == []`, `permissionMode == "dontAsk"`, single-turn `num_turns == 1`, zero `tool_use`/`tool_result` blocks and an empty temp dir on every turn, and fails closed on any violation.

For direct APIs (`--provider anthropic` or `--provider openai`), set `ANTHROPIC_API_KEY` or `OPENAI_API_KEY` and pass `--model YOUR_MODEL_ID` (API usage is billed by the provider). Codex CLI and Antigravity CLI remain unsupported until they expose a verifiable zero-tool print mode. The tutor asks for the goal and prior knowledge, offers a plan, teaches concepts, asks MCQs and free-recall questions, and gives progressive hints. Only the human types commands: `:read relative/path` explicitly confirms sharing a small UTF-8 source, `:skip` skips a pending MCQ, `:quit` ends a session. See [workflow commands](WORKFLOWS.agentk.md), [evidence & concept graph](EVIDENCE.agentk.md), and [feedback & revisions](FEEDBACK.agentk.md).

Use `mode learn|learn-repo FOLDER` to explicitly change an enrolled folder for future sessions, and `unenroll FOLDER` to remove it. Enrollment is kept in `~/.local/state/agent-kit-learning/enrollments.json` with a private directory and locked atomic writes. No files are added to the project. Exact physical folder roots cannot overlap; linked paths and case aliases resolve to the same enrollment, subfolders inherit that mode, and unrelated folders require enrollment. Removing or switching enrollment has no effect on the pinned state of a running session. Re-enroll a replaced root explicitly; stale or corrupt metadata fails closed. Registry location must be outside every enrolled root. The registry contains path, mode, filesystem identity and an enrollment identifier. Private workflow checkpoints are separate, keyed by enrollment identifier and mode. Mastery databases belong to the next opt-in phase.

## Capability and provider boundary

The host does not run a coding-agent process. Initial Claude CLI feasibility revealed zero callable tools, but a stricter invocation with `--safe-mode --restricted --tools '' --strict-mcp-config --permission-prompts none --setting-sources ''` still advertised built-in agents, slash commands, skills and plugins. It did not establish absence of managed hooks. The direct tool-free API alternative in the approved PR 1 contract is therefore the initial production adapter. Codex CLI, Claude Code CLI and Antigravity remain unsupported launch paths until their full runtime isolation is established.

The host sends requests to fixed HTTPS endpoints with no tools, plugins, MCP, code execution, agent callbacks or generic network tools. It rejects redirects and non-text/tool-call responses. Only parsed, size-bounded tutor text enters the terminal after control characters are stripped. The session cannot dispatch commands from provider text, and the model never receives the registry or local credentials. No provider response can enroll, switch, write or run a subprocess. The human explicitly chooses a source file; the host reads from a pinned directory descriptor using no-follow on each component, rejects paths outside the enrolled root, symlinks, hard links, Git internals (including case aliases), nonregular or oversized files, and confirms sharing before any provider call. Learner messages and source material are sent to the selected provider, so inspect them before sharing and avoid sensitive data. Provider retention is governed by the provider.

The managed launch boundary is the host, not an OS-wide lock on all other executables. As approved in PR 1, a user (or a separate unrestricted agent under the same Unix identity) can launch a different executable outside this host; an unconditional dedicated-folder lock across those invocations requires a separately managed OS account/container or launch policy. Interactive terminal confirmation is a user-interface gate, not proof of human identity. No claim of universal direct-CLI enforcement is made. The host itself does not spawn any coding agents or shell processes. Unsupported platform/provider arguments fail closed. Normal launch logic is untouched.

Responses are constrained to known JSON teaching kinds. MCQ answer keys stay in memory, are shuffled locally and never printed or sent in visible chat history. The learner must answer or skip before the next turn. Invalid provider output leaves conversation and pending assessment unchanged. Prompts prohibit solutions to active exercises, executable commands, patches and full code; obvious fenced code and patch markers are rejected. Text-only capability isolation prevents local actions; it cannot guarantee semantic absence of every answer in prose. Behavioral evaluation is separate from enforcement. Source citations, external URL ingestion and cross-session resume are described in [WORKFLOWS](WORKFLOWS.agentk.md). Mastery storage and editor adapters follow in PRs 4–5.

## Verify

```sh
python3 -B -m unittest discover -s learning/tests -v
sh learning/test-probe-codex-sandbox.sh
```

The source kit CI runs the optional offline tests on supported POSIX runners; normal installed repo CI and hooks do not load them. The provider adapters use standard [Anthropic Messages](https://platform.claude.com/docs/en/api/messages/create) and [OpenAI Chat Completions](https://developers.openai.com/api/reference/resources/chat) contracts. Transport tests inject fake responses and assert fixed endpoints, absence of tools, rejection of tool output and fail-closed credentials. Live API credentials were unavailable on the development machine, so live API pedagogy/compatibility is unverified. The existing CLI inventory check was a real model turn. The host cannot promise output quality until the learner pilot.

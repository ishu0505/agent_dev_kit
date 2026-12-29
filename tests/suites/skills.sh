# --- Explanation skills ----------------------------------------------------------
R="$WORK/go"
for skill in explain-d-ez explain-d-in; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
done
for skill in explain-d-ez explain-d-in learning-docs; do
  grep -q 'explain-standard.agentk.md' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill follows the explanation standard" || bad "$skill follows the explanation standard"
done
grep -q 'Explain this at about 80% of the way to ASD-STE100' "$R/.agents/kit/explain-standard.agentk.md" &&
  ok "the explanation standard is installed with the user's words" || bad "the explanation standard is installed with the user's words"
! grep -q 'explain-standard' "$KIT/templates/skills/explain-diff/SKILL.md" &&
  ok "explain-diff keeps its own rules (for comparison)" || bad "explain-diff keeps its own rules (for comparison)"
SKEL="$KIT/templates/skills/explain-d-in/page-skeleton.html"
! grep -qi '<script[^>]*src=' "$SKEL" && grep -q 'white-space: pre' "$SKEL" &&
  ok "explain-d-in skeleton: no outside scripts, code keeps its newlines" || bad "explain-d-in skeleton: no outside scripts, code keeps its newlines"
for python in python3 python; do command -v "$python" >/dev/null 2>&1 && break; done
awk '/id="quiz-data"/ { on = 1; next } on && /<\/script>/ { exit } on { print }' "$SKEL" |
  "$python" -c 'import json, sys; d = json.load(sys.stdin); assert {"level", "q", "options", "answer", "why"} <= set(d[0])' 2>/dev/null &&
  awk '/id="sim-data"/ { on = 1; next } on && /<\/script>/ { exit } on { print }' "$SKEL" |
  "$python" -c 'import json, sys; d = json.load(sys.stdin); ids = {n["id"] for n in d["nodes"]}; assert d["enabled"] and d["cases"] and all(e["from"] in ids and e["to"] in ids for e in d["edges"])' 2>/dev/null &&
  grep -q 'data-sim-step' "$SKEL" &&
  ok "explain-d-in skeleton: valid quiz and Before/After diff sim-data JSON with hunk links" || bad "explain-d-in skeleton: valid quiz and Before/After diff sim-data JSON with hunk links"

# --- write-doc -----------------------------------------------------------------
[ -f "$R/.agents/skills/write-doc/SKILL.md" ] && [ -f "$R/.claude/skills/write-doc/SKILL.md" ] &&
  grep -q '^name: write-doc$' "$R/.agents/skills/write-doc/SKILL.md" &&
  grep -q 'writing-style.agentk.md' "$R/.agents/skills/write-doc/SKILL.md" &&
  grep -q '`write-doc`' "$R/.agents/kit/writing-style.agentk.md" &&
  ok "write-doc: installed for every agent, and it and the writing standard name each other" ||
  bad "write-doc: installed for every agent, and it and the writing standard name each other"

for doc in "$KIT"/templates/docs/*.md; do
  ! grep -q 'repo-md-sync' "$doc" || grep -q 'write-doc' "$doc" ||
    bad "write-doc: $(basename "$doc") allows edits to people's docs only through repo-md-sync"
done

# --- On-request simulator, pod, contract & architecture skills ---
for skill in chat-style orca orca-pod orca-dig pod-add contract-map organize-braindump reframe sharpen arch-emulator; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
  grep '^description:' "$KIT/templates/skills/$skill/SKILL.md" | grep -q "ONLY when the user names it\|never start it without the user's yes" &&
    ok "$skill runs only on the user's request" || bad "$skill runs only on the user's request"
done
for skill in orca orca-pod orca-dig arch-emulator; do
  grep -q 'explain-standard.agentk.md' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill follows the explanation standard" || bad "$skill follows the explanation standard"
  SKEL="$KIT/templates/skills/$skill/page-skeleton.html"
  ! grep -qi '<script[^>]*src=' "$SKEL" && ! grep -qi '<link[^>]*stylesheet' "$SKEL" && grep -q 'white-space: pre' "$SKEL" &&
    ok "$skill skeleton: self-contained, code keeps its newlines" || bad "$skill skeleton: self-contained, code keeps its newlines"
  for block in sim-data quiz-data emulator-data dig-data; do
    grep -q "id=\"$block\"" "$SKEL" || continue
    awk -v id="$block" '$0 ~ "id=\"" id "\"" { on = 1; next } on && /<\/script>/ { exit } on { print }' "$SKEL" |
      "$python" -c 'import json, sys; d = json.load(sys.stdin)
if isinstance(d, dict) and "nodes" in d:
    ids = {n["id"] for n in d["nodes"]}
    assert all(e["from"] in ids and e["to"] in ids for e in d.get("edges", []))
    for f in d.get("flows", []):
        for sc in f.get("scenarios", []):
            assert all(s["from"] in ids and s["to"] in ids for s in sc.get("steps", []))' 2>/dev/null &&
      ok "$skill skeleton: the $block block is valid JSON and graph references resolve" || bad "$skill skeleton: the $block block is valid JSON and graph references resolve"
  done
done
if command -v node >/dev/null 2>&1; then
  for skel in "$KIT/templates/skills/orca/page-skeleton.html" "$KIT/templates/skills/orca-pod/page-skeleton.html" "$KIT/templates/skills/orca-dig/page-skeleton.html" "$KIT/templates/skills/explain-d-in/page-skeleton.html"; do
    awk '/^<script>$/ { on = 1; next } on && /^<\/script>$/ { exit } on { print }' "$skel" > "$WORK/skel_check.js"
    node --check "$WORK/skel_check.js" >/dev/null 2>&1 &&
      ok "$(basename "$(dirname "$skel")") skeleton: inline JS passes node --check" || bad "$(basename "$(dirname "$skel")") skeleton: inline JS passes node --check"
  done
  rm -f "$WORK/skel_check.js"
fi
! ls "$KIT/templates/skills/arch-emulator" | grep -v -E '^(SKILL\.md|.*\.agentk\.md|.*\.html)$' | grep -q '\.md$' &&
  ok "arch-emulator: its Markdown files end in .agentk.md" || bad "arch-emulator: its Markdown files end in .agentk.md"
for skill in docs-sync wrap-up; do
  grep -q 'orca/status.sh' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill asks to sync a stale orca simulator" || bad "$skill asks to sync a stale orca simulator"
done

# --- On-request mastery skills: force-learn, force-learn-deep -------------------
for skill in force-learn force-learn-deep; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
  grep '^description:' "$KIT/templates/skills/$skill/SKILL.md" | grep -q "ONLY when the user names it" &&
    ok "$skill runs only on the user's request" || bad "$skill runs only on the user's request"
  grep -q '\.agents/work/learn-' "$KIT/templates/skills/$skill/SKILL.md" &&
    grep -q 'LEARNING_DIR' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill uses .agents/work/ checklist and references learning docs" || bad "$skill uses .agents/work/ checklist and references learning docs"
done
grep -qi 'Never use multiple-choice questions' "$KIT/templates/skills/force-learn-deep/SKILL.md" &&
  ok "force-learn-deep forbids multiple-choice questions" || bad "force-learn-deep forbids multiple-choice questions"

# --- On-request engineering rigor skills: interrogate, blast-radius, formal-verify, correct, architect, refactor ---
for skill in interrogate blast-radius formal-verify correct architect refactor; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
  grep '^description:' "$KIT/templates/skills/$skill/SKILL.md" | grep -q "ONLY when the user names it" &&
    ok "$skill runs only on the user's request" || bad "$skill runs only on the user's request"
done
grep -q 'isolated attacker subagent' "$KIT/templates/skills/interrogate/SKILL.md" &&
  grep -q 'read existing review threads first' "$KIT/templates/skills/interrogate/SKILL.md" &&
  grep -q 'Amplified pre-existing code' "$KIT/templates/skills/interrogate/SKILL.md" &&
  grep -q 'Unproven leads' "$KIT/templates/skills/interrogate/SKILL.md" &&
  ok "interrogate covers isolated probes, PR review threads, amplified old code and capped unproven leads" ||
  bad "interrogate covers isolated probes, PR review threads, amplified old code and capped unproven leads"
grep -q 'coding-standard.agentk.md' "$KIT/templates/skills/refactor/SKILL.md" &&
  grep -qi 'explicit approval' "$KIT/templates/skills/refactor/SKILL.md" &&
  ok "refactor follows coding-standard.agentk.md and asks before deleting" || bad "refactor follows coding-standard.agentk.md and asks before deleting"
grep -q 'sync_commit' "$KIT/templates/skills/formal-verify/SKILL.md" &&
  grep -q 'TLA+' "$KIT/templates/skills/formal-verify/SKILL.md" &&
  grep -q 'Lean 4' "$KIT/templates/skills/formal-verify/SKILL.md" &&
  ok "formal-verify covers TLA+, Lean 4 and sync_commit drift tracking" || bad "formal-verify covers TLA+, Lean 4 and sync_commit drift tracking"
grep -q 'Benchmark and measurement vetting' "$KIT/templates/skills/arch-emulator/checklist.agentk.md" &&
  ok "arch-emulator checklist includes benchmark vetting" || bad "arch-emulator checklist includes benchmark vetting"
grep -q 'Property-Based Testing' "$KIT/templates/kit/coding-standard.agentk.md" &&
  grep -q 'No AI slop' "$KIT/templates/kit/writing-style.agentk.md" &&
  ok "coding and writing standards include PBT and anti-slop rules" || bad "coding and writing standards include PBT and anti-slop rules"

new_repo ix
I="$WORK/ix"
mkdir -p "$I/src" && printf 'def handle():\n    return 1\n' > "$I/src/api.py"
git_quiet -C "$I" add -A && git_quiet -C "$I" commit --no-verify -m "api [no-docs]"
c1=$(git -C "$I" rev-parse --short HEAD)
mkdir -p "$I/learning_docs/orca" "$I/learning_docs/interactive_l_docs" "$I/learning_docs/architecture"
printf -- '---\ntitle: Overview\nsource_paths: [src/]\nsource_commit: %s\n---\n\n# Overview\n' "$c1" > "$I/learning_docs/00-overview.agentk.md"
printf -- '---\ntitle: The API\nsource_paths: [src/]\nsource_commit: %s\n---\n\n# The API\n' "$c1" > "$I/learning_docs/01-api.agentk.md"
printf -- '---\ntitle: Review\nreviewed_commit: %s\nreviewed_paths: [src/]\n---\n\n# Review\n' "$c1" > "$I/learning_docs/architecture/2026-01-01-review.agentk.md"
STATUS=".agents/skills/orca/status.sh"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^missing	learning_docs/orca/index.html	00-overview.agentk.md,01-api.agentk.md$' &&
  ok "orca status: learning docs without an orca simulator report missing" || bad "orca status: learning docs without an orca simulator report missing" "$out"
printf '%s' "$out" | grep -q 'architecture' &&
  bad "orca status: architecture reviews are not learning docs" "$out" || ok "orca status: architecture reviews are not learning docs"
printf '<html><head>\r\n<!-- agent-kit: orca built=2026-01-01 mode=learning sources=00-overview.agentk.md@%s,01-api.agentk.md@%s -->\r\n</head></html>\r\n' "$c1" "$c1" > "$I/learning_docs/orca/index.html"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^current	learning_docs/orca/index.html	00-overview.agentk.md,01-api.agentk.md$' &&
  ok "orca status: multi-doc compressed simulator is current (CRLF too)" || bad "orca status: multi-doc compressed simulator is current (CRLF too)" "$out"
printf 'def handle():\n    return 2\n' > "$I/src/api.py"
git_quiet -C "$I" commit --no-verify -am "change [no-docs]"
c2=$(git -C "$I" rev-parse --short HEAD)
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^current	.*(learning doc stale)$' &&
  ok "orca status: says when an underlying learning doc is stale" || bad "orca status: says when an underlying learning doc is stale" "$out"
out=$(cd "$I" && sh .agents/kit/stale.sh)
printf '%s' "$out" | grep -q 'architecture\|interactive_l_docs\|/orca' &&
  bad "stale.sh skips architecture reviews and orca simulators" "$out" || ok "stale.sh skips architecture reviews and orca simulators"
edit "s/^source_commit: .*/source_commit: $c2/" "$I/learning_docs/01-api.agentk.md"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^stale	learning_docs/orca/index.html	~01-api.agentk.md' &&
  ok "orca status: simulator is stale when one compressed learning doc updates" || bad "orca status: simulator is stale when one compressed learning doc updates" "$out"
sh "$KIT/doctor.sh" --stale "$I" | grep -q 'orca simulator: stale (~01-api.agentk.md' &&
  ok "doctor --stale: reports stale orca simulator" || bad "doctor --stale: reports stale orca simulator" "$(sh "$KIT/doctor.sh" --stale "$I")"
rm "$I/learning_docs/00-overview.agentk.md" "$I/learning_docs/01-api.agentk.md"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^orphan	learning_docs/orca/index.html	00-overview.agentk.md,01-api.agentk.md$' &&
  ok "orca status: simulator whose learning docs are all gone is an orphan" || bad "orca status: simulator whose learning docs are all gone is an orphan" "$out"
printf '<html><head><!-- agent-kit: orca built=2026-01-01 mode=code source_commit=%s source_paths=src/ --></head></html>\n' "$c2" > "$I/learning_docs/orca/index.html"
(cd "$I" && sh "$STATUS") | grep -q '^current	learning_docs/orca/index.html	mode=code@' &&
  ok "orca status: mode=code simulator is current at its commit" || bad "orca status: mode=code simulator is current at its commit"
[ -z "$(git -C "$I" status --porcelain -- learning_docs)" ] &&
  ok "orca simulators and architecture reviews stay local in share mode agent" || bad "orca simulators and architecture reviews stay local in share mode agent" "$(git -C "$I" status --porcelain)"

WS="$WORK/ws"
for name in front back; do
  new_repo "$name"
  mkdir -p "$WORK/$name/src/api"
  printf 'x = 1\n' > "$WORK/$name/app.py"
  printf 'x = 1\n' > "$WORK/$name/src/api/client.py"
  printf '# Test repository\n' > "$WORK/$name/AGENTS.md"
  git_quiet -C "$WORK/$name" add -A
  git_quiet -C "$WORK/$name" commit --no-verify -m init
done
mkdir "$WS"
mv "$WORK/front" "$WORK/back" "$WS/"

# Multi-repo orca-pod status across zero-copy linked workspace repos.
WSPOD="$WORK/wspod"; mkdir -p "$WSPOD"
AGENT_KIT_STATE="$WORK/state"
export AGENT_KIT_STATE
(cd "$WSPOD" && sh "$KIT/templates/workspace/workspace.sh" init --name aipod > /dev/null 2>&1)
(cd "$WSPOD" && sh .agent-workspace/kit/workspace.sh add "$WS/front" "$WS/back" > /dev/null 2>&1)
POD_STATUS="$KIT/templates/skills/orca-pod/status.sh"
out=$(sh "$POD_STATUS" "$WSPOD")
printf '%s' "$out" | grep -q '^missing	\.agent-workspace/orca/index\.html	front,back$' &&
  ok "orca-pod status: workspace without pod page reports missing" || bad "orca-pod status: workspace without pod page reports missing" "$out"
sf=$(git -C "$WS/front" rev-parse --short HEAD); sb=$(git -C "$WS/back" rev-parse --short HEAD)
mkdir -p "$WSPOD/.agent-workspace/orca"
printf '<html><head>\r\n<!-- agent-kit: orca-pod built=2026-01-01 repos=front@%s,back@%s -->\r\n</head></html>\r\n' "$sf" "$sb" > "$WSPOD/.agent-workspace/orca/index.html"
out=$(sh "$POD_STATUS" "$WSPOD")
printf '%s' "$out" | grep -q '^current	\.agent-workspace/orca/index\.html	front,back$' &&
  ok "orca-pod status: pod page matching all linked repo HEADs is current (CRLF too)" || bad "orca-pod status: pod page matching all linked repo HEADs is current (CRLF too)" "$out"
echo 'z = 2' >> "$WS/back/app.py" && git_quiet -C "$WS/back" commit -am "advance back"
out=$(sh "$POD_STATUS" "$WSPOD")
printf '%s' "$out" | grep -q '^stale	\.agent-workspace/orca/index\.html	~back$' &&
  sh "$KIT/doctor.sh" --stale "$WSPOD" | grep -q 'orca-pod simulator: stale (~back)' &&
  ok "orca-pod status & doctor --stale: advancing one linked repo marks pod simulator stale" ||
  bad "orca-pod status & doctor --stale: advancing one linked repo marks pod simulator stale" "$out"

mkdir -p "$I/learning_docs/orca/digs" "$WSPOD/.agent-workspace/orca/digs"
printf '<html><head><!-- agent-kit: orca-dig built=2026-01-01 scope=repo source_commit=%s source_paths=src/ --></head></html>\n' "$c1" > "$I/learning_docs/orca/digs/split.html"
(cd "$I" && sh "$STATUS") | grep -q '^stale	learning_docs/orca/digs/split.html	1 commit(s) behind' &&
  sh "$KIT/doctor.sh" --stale "$I" | grep -q 'orca-dig: learning_docs/orca/digs/split.html — 1 commit(s) behind' &&
  ok "orca-dig status & doctor --stale: reports repo dig commits behind" ||
  bad "orca-dig status & doctor --stale: reports repo dig commits behind" "$(cd "$I" && sh "$STATUS")"
printf '<html><head><!-- agent-kit: orca-dig built=2026-01-01 scope=workspace repos=front@%s,back@%s --></head></html>\n' "$sf" "$sb" > "$WSPOD/.agent-workspace/orca/digs/flow.html"
(cd "$WSPOD" && sh "$POD_STATUS" .) | grep -q '^stale	\.agent-workspace/orca/digs/flow.html	1 commit(s) behind (back:+1)' &&
  sh "$KIT/doctor.sh" --stale "$WSPOD" | grep -q 'orca-dig: \.agent-workspace/orca/digs/flow.html — 1 commit(s) behind' &&
  ok "orca-dig status & doctor --stale: reports workspace dig commits behind" ||
  bad "orca-dig status & doctor --stale: reports workspace dig commits behind" "$(cd "$WSPOD" && sh "$POD_STATUS" .)"

# workspace.sh upgrade detects older v1 orca/orca-pod simulators and stays quiet once upgraded to v2
mkdir -p "$WS/front/learning_docs/orca"
printf '<html><head><!-- agent-kit: orca built=2026-01-01 mode=code source_commit=%s --></head></html>\n' "$sf" > "$WS/front/learning_docs/orca/index.html"
out=$(cd "$WSPOD" && AGENT_KIT_HOME="$KIT" sh .agent-workspace/kit/workspace.sh upgrade 2>&1)
printf '%s\n' "$out" | grep -q 'Orca simulators needing upgrade/sync:' &&
  printf '%s\n' "$out" | grep -q '\.agent-workspace/orca/index\.html (older UI engine)' &&
  printf '%s\n' "$out" | grep -q 'learning_docs/orca/index\.html (older UI engine)' &&
  ok "workspace.sh upgrade: detects older v1 orca-pod and repo orca simulators" ||
  bad "workspace.sh upgrade: detects older v1 orca-pod and repo orca simulators" "$out"
git -C "$WS/front" checkout -- src/api/client.py
sb2=$(git -C "$WS/back" rev-parse --short HEAD)
printf '<html><head><!-- agent-kit: orca-pod built=2026-01-01 engine=v2 repos=front@%s,back@%s --></head></html>\n' "$sf" "$sb2" > "$WSPOD/.agent-workspace/orca/index.html"
printf '<html><head><!-- agent-kit: orca built=2026-01-01 engine=v2 mode=code source_commit=%s source_paths=src/ --></head></html>\n' "$sf" > "$WS/front/learning_docs/orca/index.html"
out=$(cd "$WSPOD" && AGENT_KIT_HOME="$KIT" sh .agent-workspace/kit/workspace.sh upgrade 2>&1)
printf '%s\n' "$out" | grep -q 'Orca simulators needing upgrade/sync:' &&
  bad "workspace.sh upgrade: silent on Orca simulators once engine=v2 and current" "$out" ||
  ok "workspace.sh upgrade: silent on Orca simulators once engine=v2 and current"

# --- ws-goals: workspace-level multi-repo goals + handoffs + upgrade safety ---
[ -x "$WSPOD/.agent-workspace/kit/ws-goals.sh" ] &&
  [ -f "$WSPOD/.agents/skills/ws-goals/SKILL.md" ] &&
  [ -f "$WSPOD/.claude/skills/ws-goals/SKILL.md" ] &&
  ok "workspace.sh upgrade: installs ws-goals.sh and ws-goals skill into existing workspaces" ||
  bad "workspace.sh upgrade: installs ws-goals.sh and ws-goals skill into existing workspaces"

# Add a goal, fan out to kit repo (front) + inline non-kit repo (plain)
gid=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh add "Add billing limits across front and plain")
[ "$gid" = "G-001" ] && ok "ws-goals add: allocates G-001 in GOALS.agentk.md" ||
  bad "ws-goals add: allocates G-001 in GOALS.agentk.md" "$gid"
tid=$(cd "$WS/front" && sh .agents/kit/todo.sh add task "Show billing limit UI")
out=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid" "front#$tid" 2>&1) &&
  out2=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid" plain --inline "Add BILLING_LIMIT env var" 2>&1) &&
  ok "ws-goals link: links kit repo todo and non-kit inline step" ||
  bad "ws-goals link: links kit repo todo and non-kit inline step" "$out / $out2"

# Start goal + create numbered handoff packet
gfile=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh start "$gid")
hfile=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh handoff "$gid" 01_front)
[ -f "$WSPOD/$gfile" ] && [ -f "$WSPOD/$hfile" ] &&
  grep -q 'Goal G-001' "$WSPOD/$gfile" && grep -q 'Todo: front#T-' "$WSPOD/$hfile" &&
  ok "ws-goals start & handoff: creates GOAL.agentk.md and numbered handoff packet" ||
  bad "ws-goals start & handoff: creates GOAL.agentk.md and numbered handoff packet" "$gfile / $hfile"

# Live list, status, and ws-hook session-start summary
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list)
printf '%s\n' "$lout" | grep -q "^G-001	doing	0/2	front#${tid}	Add billing limits" &&
  ok "ws-goals list: reads live child status (0/2, next front#$tid)" ||
  bad "ws-goals list: reads live child status (0/2, next front#$tid)" "$lout"
hout=$(cd "$WSPOD" && printf '{}' | sh .agent-workspace/kit/ws-hook.sh session-start)
sout=$(cd "$WSPOD" && sh .agent-workspace/kit/workspace.sh status)
printf '%s\n' "$hout" | grep -q "1 goal(s) in GOALS.agentk.md; active: G-001 (0/2 done, next: front#${tid})" &&
  printf '%s\n' "$sout" | grep -q "goals: 1 goal(s) in GOALS.agentk.md" &&
  ok "ws-hook & workspace status: surface compact active workspace goal line" ||
  bad "ws-hook & workspace status: surface compact active workspace goal line" "$hout"

# Done refuses while children are open
if out=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh done "$gid" 2>&1); then
  bad "ws-goals done: refuses while child todos are still open" "$out"
else
  printf '%s\n' "$out" | grep -q "still has unfinished children" &&
    ok "ws-goals done: refuses while child todos are still open" ||
    bad "ws-goals done: refuses while child todos are still open" "$out"
fi

# Closing repo todo live-updates progress without manual sync
(cd "$WS/front" && sh .agents/kit/todo.sh done "$tid" >/dev/null)
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list)
printf '%s\n' "$lout" | grep -q "^G-001	doing	1/2	plain:inline	" &&
  ok "ws-goals list: live-updates to 1/2 when repo todo closes" ||
  bad "ws-goals list: live-updates to 1/2 when repo todo closes" "$lout"

# Marking inline step done makes goal ready; upgrade preserves GOALS.agentk.md
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh check-inline "$gid" plain >/dev/null)
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list ready)
printf '%s\n' "$lout" | grep -q "^G-001	ready	2/2	-	" &&
  ok "ws-goals check-inline & list ready: marks goal ready when all children finish" ||
  bad "ws-goals check-inline & list ready: marks goal ready when all children finish" "$lout"
(cd "$WSPOD" && AGENT_KIT_HOME="$KIT" sh .agent-workspace/kit/workspace.sh upgrade >/dev/null 2>&1)
grep -q '^## G-001:' "$WSPOD/GOALS.agentk.md" &&
  ok "workspace.sh upgrade: preserves existing GOALS.agentk.md" ||
  bad "workspace.sh upgrade: preserves existing GOALS.agentk.md"

# Closing goal deletes block and removes .agent-workspace/goals/G-001-*
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh done "$gid" >/dev/null)
! grep -q '^## G-001:' "$WSPOD/GOALS.agentk.md" && [ ! -e "$WSPOD/$gfile" ] &&
  ok "ws-goals done: deletes goal block and cleans up working folder" ||
  bad "ws-goals done: deletes goal block and cleans up working folder"

# Unlinked repo in a goal is reported cleanly as unlinked, and check-inline matches literally (not as regex)
gid2=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh add "Dropped repo test")
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid2" ghost#T-001 >/dev/null)
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid2" "v1.svc" --inline "step A" >/dev/null)
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid2" "v1Xsvc" --inline "step B" >/dev/null)
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh check-inline "$gid2" "v1.svc" >/dev/null)
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list)
sout2=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh show "$gid2")
printf '%s\n' "$lout" | grep -q "^G-002	open	1/3	ghost#T-001(unlinked)	" &&
  printf '%s\n' "$sout2" | grep -q '`v1\.svc:inline-done`' &&
  printf '%s\n' "$sout2" | grep -q '`v1Xsvc:inline`' &&
  ok "ws-goals: flags unlinked repo and check-inline matches dots literally" ||
  bad "ws-goals: flags unlinked repo and check-inline matches dots literally" "$lout / $sout2"
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh done --force "$gid2" >/dev/null)
unset AGENT_KIT_STATE

# --- repo-md-sync: the people's own Markdown, edited only after a yes ---------
[ -f "$R/.agents/skills/repo-md-sync/SKILL.md" ] && [ -f "$R/.claude/skills/repo-md-sync/SKILL.md" ] &&
  grep -q '^name: repo-md-sync$' "$R/.agents/skills/repo-md-sync/SKILL.md" &&
  ok "repo-md-sync: installed for every agent, name matches its folder" || bad "repo-md-sync: installed for every agent, name matches its folder"
grep '^description:' "$KIT/templates/skills/repo-md-sync/SKILL.md" | grep -q "ONLY when the user names it" &&
  ok "repo-md-sync runs only on the user's request" || bad "repo-md-sync runs only on the user's request"
for skill in docs-sync wrap-up catch-up; do
  grep -q 'Never offer, ask about or start that skill yourself\|Never start `repo-md-sync`' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill never starts repo-md-sync itself" || bad "$skill never starts repo-md-sync itself"
done
new_repo rmd
M="$WORK/rmd"
mkdir -p "$M/src" "$M/docs" "$M/svc" "$M/node_modules/x"
printf 'x = 1\n' > "$M/src/app.py"; printf 'y = 1\n' > "$M/svc/main.py"
printf '# App\r\n' > "$M/README.md"; printf '# Guide\n' > "$M/docs/guide.md"
printf '# Svc\n<!-- agent-kit: source_paths main.py -->\n' > "$M/svc/README.md"
printf '# Kit\n' > "$M/svc/README.agentk.md"; printf '# Dep\n' > "$M/node_modules/x/README.md"
git_quiet -C "$M" add -A && git_quiet -C "$M" commit --no-verify -m "docs [no-docs]"
printf 'y = 2\n' > "$M/svc/main.py"; printf 'z = 1\n' > "$M/svc/other.py"; printf '# New\n' > "$M/docs/new.md"
LIST=".agents/skills/repo-md-sync/list.sh"
out=$(cd "$M" && sh "$LIST")
printf '%s\n' "$out" | grep -q "^README.md	[0-9-]*	2	\.$" &&
  ok "repo-md-sync list: the root README counts every other file changed since (CRLF too)" || bad "repo-md-sync list: the root README counts every other file changed since (CRLF too)" "$out"
printf '%s\n' "$out" | grep -q "^svc/README.md	[0-9-]*	1	svc/main.py $" &&
  ok "repo-md-sync list: a source_paths line narrows the scope" || bad "repo-md-sync list: a source_paths line narrows the scope" "$out"
printf '%s\n' "$out" | grep -q "^docs/guide.md	[0-9-]*	0	docs$" && printf '%s\n' "$out" | grep -q "^docs/new.md	uncommitted	-	docs$" &&
  ok "repo-md-sync list: an unchanged doc shows 0, a new one is uncommitted" || bad "repo-md-sync list: an unchanged doc shows 0, a new one is uncommitted" "$out"
printf '%s\n' "$out" | grep -q 'agentk\|AGENTS\|CLAUDE\|SKILL\|node_modules\|^\.agents\|KIT' &&
  bad "repo-md-sync list: leaves out kit docs, agent files and skipped folders" "$out" || ok "repo-md-sync list: leaves out kit docs, agent files and skipped folders"
[ "$(git -C "$M" status --porcelain -- README.md docs/guide.md)" = "" ] &&
  ok "repo-md-sync list: changes no file" || bad "repo-md-sync list: changes no file"

# --- BASE_BRANCH: reference branch per repo & workspace -----------------------
new_repo bbrepo
BB="$WORK/bbrepo"
git_quiet -C "$BB" checkout -q -b dev
mkdir -p "$BB/src"
printf 'x = 1\n' > "$BB/src/app.py"
printf '# Repo\n| Path | What |\n|---|---|\n| `src/app.py` | app |\n' > "$BB/AGENTS.md"
git_quiet -C "$BB" add -A && git_quiet -C "$BB" commit --no-verify -m "dev base [no-docs]"
# Explicit BASE_BRANCH in agent-kit.conf wins over main/master/current
printf 'BASE_BRANCH="dev"\n' >> "$BB/.agents/agent-kit.conf"
git_quiet -C "$BB" checkout -q -b feat/new-work
printf 'x = 2\n' > "$BB/src/app.py"
git_quiet -C "$BB" add -A && git_quiet -C "$BB" commit --no-verify -m "feat change [no-docs]"
bb_resolved=$(cd "$BB" && . ./.agents/kit/lib.sh && load_conf && base_branch)
[ "$bb_resolved" = "dev" ] &&
  ok "base_branch: reads explicit BASE_BRANCH from agent-kit.conf" ||
  bad "base_branch: reads explicit BASE_BRANCH from agent-kit.conf" "$bb_resolved"
# stale.sh since (no <ref>) defaults to BASE_BRANCH
st_out=$(cd "$BB" && sh .agents/kit/stale.sh since)
printf '%s\n' "$st_out" | grep -q '^AGENTS.md	1 changed: src/app.py ' &&
  ok "stale.sh since: defaults to BASE_BRANCH when <ref> is omitted" ||
  bad "stale.sh since: defaults to BASE_BRANCH when <ref> is omitted" "$st_out"
# doctor.sh and doctor.sh --stale report current branch vs BASE_BRANCH
doc_out=$(sh "$KIT/doctor.sh" --stale "$BB")
printf '%s\n' "$doc_out" | grep -q 'branch: feat/new-work (base: dev)' &&
  printf '%s\n' "$doc_out" | grep -q 'branch: feat/new-work (not base dev)' &&
  ok "doctor --stale: shows feature branch against configured BASE_BRANCH" ||
  bad "doctor --stale: shows feature branch against configured BASE_BRANCH" "$doc_out"
# Workspace table (Base column) and status (BRANCH column) reflect BASE_BRANCH
WSBB="$WORK/ws-base"
mkdir -p "$WSBB"
AGENT_KIT_STATE="$WORK/state-bb"
export AGENT_KIT_STATE
(cd "$WSBB" && sh "$KIT/templates/workspace/workspace.sh" init --name basews >/dev/null 2>&1)
(cd "$WSBB" && sh .agent-workspace/kit/workspace.sh add "$BB" >/dev/null 2>&1)
ws_stat=$(cd "$WSBB" && sh .agent-workspace/kit/workspace.sh status)
grep -q '| `bbrepo` .*| `dev` |' "$WSBB/WORKSPACE.agentk.md" &&
  printf '%s\n' "$ws_stat" | grep -q 'feat/new-work (base: dev)' &&
  ok "workspace: WORKSPACE.agentk.md Base column and status BRANCH show BASE_BRANCH" ||
  bad "workspace: WORKSPACE.agentk.md Base column and status BRANCH show BASE_BRANCH" "$(cat "$WSBB/WORKSPACE.agentk.md") / $ws_stat"
unset AGENT_KIT_STATE

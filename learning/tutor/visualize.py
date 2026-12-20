"""Safe, read-only Mermaid and standalone HTML visualizations of concept mastery."""

import html
import json
import os
import stat

from .data_ops import _validate_export_target
from .enrollment import TutorError
from .graph import search_graph

MAX_VISUAL_BYTES = 512 * 1024


def _mermaid_label(text):
    cleaned = "".join(ch for ch in text if ch.isprintable()).replace('"', "'").replace("\n", " ")
    return cleaned[:80]


def render_concept_mermaid(graph, mastery, query=""):
    """Render matching concepts, joint-premise chains and derived status as Mermaid."""
    matched, chains = search_graph(graph, query)
    if not matched:
        return "flowchart TD\n    empty[\"No matching concepts in personal graph\"]"
    lines = ["flowchart TD"]
    ids = {node["id"] for node in matched}
    for node in matched:
        cid = node["id"]
        status = mastery.get(cid, {}).get("status", "unassessed")
        safe_id = "c_" + cid.replace("-", "_")
        label = _mermaid_label(f"{node['name']} [{status}]")
        lines.append(f'    {safe_id}["{label}"]')
    for idx, chain in enumerate(chains):
        if chain["conclusion"] not in ids or any(p not in ids for p in chain["premises"]):
            continue
        concl_id = "c_" + chain["conclusion"].replace("-", "_")
        rel = chain["relation"]
        if len(chain["premises"]) == 1:
            prem_id = "c_" + chain["premises"][0].replace("-", "_")
            lines.append(f"    {prem_id} -->|{rel}| {concl_id}")
        else:
            junc = f"j_{idx}"
            lines.append(f'    {junc}(("joint {rel}"))')
            for premise in chain["premises"]:
                lines.append(f"    c_{premise.replace('-', '_')} --> {junc}")
            lines.append(f"    {junc} --> {concl_id}")
    return "\n".join(lines)


def _build_html_document(matched, chains, mastery):
    """Build a self-contained, zero-network, strictly escaped HTML explorer (no answer keys)."""
    payload = {
        "concepts": [
            {
                "id": node["id"],
                "name": node["name"],
                "statement": node["statement"],
                "aliases": node["aliases"],
                "status": mastery.get(node["id"], {}).get("status", "unassessed"),
                "misconceptions": mastery.get(node["id"], {}).get("open_misconceptions", []),
                "evidence_count": mastery.get(node["id"], {}).get("evidence_count", 0),
                "sources": len(node["provenance"]),
            }
            for node in matched
        ],
        "chains": [
            {"premises": ch["premises"], "conclusion": ch["conclusion"], "relation": ch["relation"]}
            for ch in chains
        ],
    }
    safe_json = json.dumps(payload, ensure_ascii=True).replace("<", "\\u003c").replace(">", "\\u003e")
    cards = []
    for item in payload["concepts"]:
        misc_html = "".join(f"<li>{html.escape(m)}</li>" for m in item["misconceptions"])
        misc_block = f"<ul>{misc_html}</ul>" if misc_html else ""
        cards.append(
            f'<article class="card" data-status="{html.escape(item["status"])}" data-id="{html.escape(item["id"])}">'
            f'<header><strong>{html.escape(item["name"])}</strong> '
            f'<span class="badge {html.escape(item["status"])}">{html.escape(item["status"])}</span></header>'
            f'<p>{html.escape(item["statement"])}</p>'
            f'<small>id: {html.escape(item["id"])} · evidence: {item["evidence_count"]} · sources: {item["sources"]}</small>'
            f'{misc_block}</article>'
        )
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Personal Concept Graph (Read-Only)</title>
<style>
body {{ font-family: system-ui, sans-serif; margin: 24px; background: #0f172a; color: #e2e8f0; }}
h1 {{ font-size: 1.4rem; margin-bottom: 4px; }}
.note {{ color: #94a3b8; font-size: 0.9rem; margin-bottom: 16px; }}
.filters button {{ margin-right: 6px; padding: 6px 10px; border-radius: 6px; border: 1px solid #334155; background: #1e293b; color: #e2e8f0; cursor: pointer; }}
.grid {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); gap: 12px; margin-top: 16px; }}
.card {{ background: #1e293b; border: 1px solid #334155; border-radius: 8px; padding: 12px; }}
.badge {{ font-size: 0.75rem; padding: 2px 6px; border-radius: 4px; text-transform: uppercase; }}
.badge.demonstrated {{ background: #065f46; color: #a7f3d0; }}
.badge.emerging {{ background: #1e40af; color: #bfdbfe; }}
.badge.gap {{ background: #991b1b; color: #fecaca; }}
.badge.stale {{ background: #92400e; color: #fde68a; }}
.badge.unassessed {{ background: #334155; color: #cbd5e1; }}
</style>
</head>
<body>
<h1>Personal Concept Graph &amp; Revision Explorer</h1>
<p class="note">Read-only projection. Presence in the graph is coverage only, not proof of mastery. No pending answer keys included.</p>
<div class="filters">
  <button onclick="filterStatus('all')">All</button>
  <button onclick="filterStatus('stale')">Stale</button>
  <button onclick="filterStatus('gap')">Gap</button>
  <button onclick="filterStatus('emerging')">Emerging</button>
  <button onclick="filterStatus('demonstrated')">Demonstrated</button>
  <button onclick="filterStatus('unassessed')">Unassessed</button>
</div>
<section class="grid" id="cards">{"".join(cards)}</section>
<script>
const GRAPH_DATA = {safe_json};
function filterStatus(status) {{
  for (const card of document.querySelectorAll('.card')) {{
    card.style.display = (status === 'all' || card.dataset.status === status) ? '' : 'none';
  }}
}}
</script>
</body>
</html>
"""


def write_concept_html(registry, graph, mastery, out_path, query=""):
    """Write a standalone read-only HTML concept visualization to a validated new path."""
    matched, chains = search_graph(graph, query)
    document = _build_html_document(matched, chains, mastery)
    encoded = document.encode("utf-8")
    if len(encoded) > MAX_VISUAL_BYTES:
        raise TutorError("Visualization exceeds the maximum allowed size. Narrow the query.")
    with registry._locked():
        entries = registry._load()
        target = _validate_export_target(registry, entries, out_path)
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
        if hasattr(os, "O_NOFOLLOW"):
            flags |= os.O_NOFOLLOW
        descriptor = os.open(target, flags, 0o600)
        try:
            with os.fdopen(descriptor, "wb") as stream:
                info = os.fstat(stream.fileno())
                if not stat.S_ISREG(info.st_mode):
                    raise TutorError("Visualization target is not a regular file.")
                stream.write(encoded)
                stream.flush()
                os.fsync(stream.fileno())
        except BaseException:
            try:
                target.unlink()
            except FileNotFoundError:
                pass
            raise
        return target

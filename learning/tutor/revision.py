"""Evidence-driven cross-project retrieval practice and revision queue."""

from .enrollment import Enrollment, MODES, TutorError
from .evidence import EvidenceStore, check_freshness, derive_mastery
from .graph import ConceptGraphStore, filter_graph_for_entry
from .sources import SourceReader

STATUS_PRIORITY = {
    "stale": (0, "underlying local source changed since last check"),
    "gap": (1, "recent incorrect/skipped attempt or open misconception"),
    "emerging": (2, "initial or unevaluated understanding needs reinforcement"),
    "demonstrated": (3, "spaced retrieval refresh (oldest verified first)"),
    "unassessed": (4, "present in concept graph (coverage only), never assessed"),
}


def collect_cross_project_mastery(registry, entry=None, reader=None):
    """Aggregate read-only evidence and freshness across one or all enrolled folders."""
    with registry._locked():
        entries = [entry] if entry is not None else list(registry._load().values())
        _, graph = ConceptGraphStore(registry)._read()
        all_events = []
        stale_ids = set()
        for item in entries:
            item_events = []
            for mode in MODES:
                mode_entry = Enrollment(item.root, mode, item.device, item.inode, item.identifier)
                _, evs = EvidenceStore(registry, mode_entry)._read()
                item_events.extend(evs)
            if not item_events:
                continue
            item_events.sort(key=lambda e: e["timestamp"])
            all_events.extend(item_events)
            if reader is not None and entry is not None and item.identifier == entry.identifier:
                stale_ids.update(check_freshness(item_events, reader))
            else:
                try:
                    with SourceReader(item) as item_reader:
                        stale_ids.update(check_freshness(item_events, item_reader))
                except (TutorError, OSError):
                    for ev in item_events:
                        if any(ref["kind"] == "local" for ref in ev["source_refs"]):
                            stale_ids.add(ev["event_id"])
    if entry is not None:
        graph = filter_graph_for_entry(graph, entry.identifier)
    all_events.sort(key=lambda e: e["timestamp"])
    return graph, derive_mastery(all_events, stale_ids)


def build_revision_queue(registry, entry=None, reader=None, limit=10):
    """Build a prioritized, explainable list of concepts due for retrieval practice."""
    graph, mastery = collect_cross_project_mastery(registry, entry=entry, reader=reader)
    concepts = graph.get("concepts", {})
    candidate_ids = set(concepts.keys()) | set(mastery.keys())
    if entry is not None:
        owned_graph_ids = {
            cid for cid, node in concepts.items()
            if any(p["enrollment_id"] == entry.identifier for p in node["provenance"])
        }
        candidate_ids = owned_graph_ids | set(mastery.keys())
    items = []
    for cid in candidate_ids:
        node = concepts.get(cid)
        info = mastery.get(cid)
        status = info["status"] if info else "unassessed"
        rank, reason = STATUS_PRIORITY[status]
        last_ts = info["last_timestamp"] if info else ""
        items.append({
            "concept_id": cid,
            "name": node["name"] if node else cid,
            "statement": node["statement"] if node else "",
            "status": status,
            "priority_rank": rank,
            "reason": reason,
            "open_misconceptions": list(info["open_misconceptions"]) if info else [],
            "last_timestamp": last_ts,
            "evidence_count": info["evidence_count"] if info else 0,
        })
    items.sort(key=lambda x: (x["priority_rank"], x["last_timestamp"], x["concept_id"]))
    return items[:limit]

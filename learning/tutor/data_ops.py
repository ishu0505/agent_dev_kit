"""Opt-in export and deletion operations for centralized learning data."""

import json
import os
import stat
from pathlib import Path

from .checkpoint import CheckpointStore
from .enrollment import Enrollment, MODES, TutorError, overlaps
from .evidence import EvidenceStore, utc_now
from .graph import ConceptGraphStore

MAX_EXPORT_BYTES = 4 * 1024 * 1024


def _sanitize_workflow(workflow):
    """Strip private pending MCQ answer keys before exporting workflow state."""
    if not isinstance(workflow, dict):
        return None
    sanitized = dict(workflow)
    pending = sanitized.get("pending")
    if isinstance(pending, dict):
        sanitized["pending"] = {k: v for k, v in pending.items() if k != "answer_index"}
    return sanitized


def _validate_export_target(registry, entries, out_path):
    target = Path(out_path).expanduser()
    if target.is_symlink() or target.exists():
        raise TutorError("Choose a new file path for export; refusing to overwrite or follow an existing path.")
    parent = target.parent.resolve(strict=True)
    if not parent.is_dir():
        raise TutorError("Export parent directory must already exist.")
    resolved = parent / target.name
    if overlaps(resolved, registry.directory):
        raise TutorError("Export path must be outside the learning state directory.")
    for entry in entries.values():
        if overlaps(resolved, entry.root):
            raise TutorError("Export path must be outside every enrolled learning folder.")
    return resolved


def _filter_graph_for_entry(graph_data, identifier):
    """Filter personal concept graph to concepts and chains referencing one enrollment."""
    concepts = {}
    for cid, node in graph_data["concepts"].items():
        matching_prov = [p for p in node["provenance"] if p["enrollment_id"] == identifier]
        if matching_prov:
            concepts[cid] = {**node, "provenance": matching_prov}
    chains = []
    for chain in graph_data["chains"]:
        matching_prov = [p for p in chain["provenance"] if p["enrollment_id"] == identifier]
        if matching_prov and chain["conclusion"] in concepts and all(p in concepts for p in chain["premises"]):
            chains.append({**chain, "provenance": matching_prov})
    return {"concepts": concepts, "chains": chains}


def export_learning_data(registry, out_path, entry=None):
    """Export redacted learning evidence, workflows and concept graph to a new JSON file."""
    with registry._locked():
        entries = registry._load()
        target = _validate_export_target(registry, entries, out_path)
        selected = [entry] if entry is not None else list(entries.values())
        graph_store = ConceptGraphStore(registry)
        _, graph_data = graph_store._read()
        if entry is not None:
            graph_data = _filter_graph_for_entry(graph_data, entry.identifier)
        exported_enrollments = []
        for item in selected:
            modes_data = {}
            for mode in MODES:
                mode_entry = Enrollment(item.root, mode, item.device, item.inode, item.identifier)
                ev_rev, ev_events = EvidenceStore(registry, mode_entry)._read()
                cp_rev, cp_workflow = CheckpointStore(registry, mode_entry)._read()
                if ev_rev == 0 and cp_rev == 0:
                    continue
                modes_data[mode] = {
                    "evidence": ev_events,
                    "workflow": _sanitize_workflow(cp_workflow),
                }
            exported_enrollments.append({
                "identifier": item.identifier,
                "root": str(item.root),
                "mode": item.mode,
                "records": modes_data,
            })
        payload = {
            "version": 1,
            "exported_at": utc_now(),
            "scope": "single" if entry is not None else "all",
            "concept_graph": graph_data,
            "enrollments": exported_enrollments,
        }
        encoded = json.dumps(payload, ensure_ascii=True, indent=2).encode("utf-8")
        if len(encoded) > MAX_EXPORT_BYTES:
            raise TutorError("Export exceeds the maximum allowed size.")
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
        if hasattr(os, "O_NOFOLLOW"):
            flags |= os.O_NOFOLLOW
        descriptor = os.open(target, flags, 0o600)
        try:
            with os.fdopen(descriptor, "wb") as stream:
                info = os.fstat(stream.fileno())
                if not stat.S_ISREG(info.st_mode):
                    raise TutorError("Export target is not a regular file.")
                stream.write(encoded)
                stream.flush()
                os.fsync(stream.fileno())
        except BaseException:
            if target.exists():
                target.unlink()
            raise
        return target


def delete_enrollment_data(registry, entry):
    """Delete checkpoints and evidence ledgers for an enrollment across all modes."""
    removed = 0
    with registry._locked():
        for mode in MODES:
            for prefix in ("session", "evidence"):
                path = registry.directory / f"{prefix}-{entry.identifier}-{mode}.json"
                try:
                    path.unlink()
                    removed += 1
                except FileNotFoundError:
                    pass
    return removed


def delete_orphaned_data(registry):
    """Delete checkpoints and evidence files belonging to no active enrollment."""
    removed = 0
    with registry._locked():
        active_ids = {entry.identifier for entry in registry._load().values()}
        for path in list(registry.directory.iterdir()):
            name = path.name
            if not name.endswith(".json"):
                continue
            for prefix in ("session-", "evidence-"):
                if not name.startswith(prefix):
                    continue
                stem = name[len(prefix):-len(".json")]
                identifier, sep, mode = stem.partition("-")
                if sep and mode in MODES and len(identifier) == 32 and identifier not in active_ids:
                    try:
                        path.unlink()
                        removed += 1
                    except FileNotFoundError:
                        pass
    return removed


def delete_concept_graph(registry):
    """Delete the centralized personal concept graph."""
    store = ConceptGraphStore(registry)
    store.delete()

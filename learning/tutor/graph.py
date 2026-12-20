"""Personal cross-project concept graph with first-identity merge semantics."""

import fnmatch
import re
import uuid

from .enrollment import MODES, TutorError
from .evidence import CONCEPT_ID_RE, clean_short_text, utc_now, validate_concept_id
from .storage import read_json, write_json

MAX_GRAPH_BYTES = 512 * 1024
MAX_CONCEPTS = 500
MAX_CHAINS = 1000
MAX_ALIASES = 12
MAX_PROVENANCE = 32
MAX_PREMISES = 6
RELATIONS = ("requires", "implies")
CHAIN_ID_RE = re.compile(r"^ch_[0-9a-f]{12}$")


class GraphError(TutorError):
    """The personal concept graph could not be safely loaded or saved."""


class GraphConflict(GraphError):
    """Another admitted session updated the personal concept graph."""


def _validate_provenance_point(point):
    if not isinstance(point, dict) or set(point) != {"enrollment_id", "mode"}:
        raise ValueError("Invalid provenance point")
    eid, mode = point["enrollment_id"], point["mode"]
    if not isinstance(eid, str) or len(eid) != 32 or any(c not in "0123456789abcdef" for c in eid):
        raise ValueError("Invalid provenance enrollment identifier")
    if mode not in MODES:
        raise ValueError("Invalid provenance mode")
    return {"enrollment_id": eid, "mode": mode}


def _union_provenance(target, additions):
    seen = {(p["enrollment_id"], p["mode"]) for p in target}
    merged = list(target)
    for point in additions:
        key = (point["enrollment_id"], point["mode"])
        if key not in seen and len(merged) < MAX_PROVENANCE:
            merged.append(point)
            seen.add(key)
    return merged


def validate_concept_proposal(item):
    """Validate a bounded concept proposal before merging into the graph."""
    if not isinstance(item, dict) or not set(item).issubset({"id", "name", "statement", "aliases"}):
        raise ValueError("Invalid concept proposal keys")
    if not {"id", "name", "statement"}.issubset(item):
        raise ValueError("Concept proposal requires id, name and statement")
    cid = validate_concept_id(item["id"])
    name = clean_short_text(item["name"], 120)
    statement = clean_short_text(item["statement"], 512)
    raw_aliases = item.get("aliases", [])
    if not isinstance(raw_aliases, list) or len(raw_aliases) > MAX_ALIASES:
        raise ValueError("Invalid concept aliases")
    aliases = list(dict.fromkeys(clean_short_text(a, 256) for a in raw_aliases if a != statement))
    return {"id": cid, "name": name, "statement": statement, "aliases": aliases}


def validate_chain_proposal(item):
    """Validate a joint-premise reasoning or prerequisite chain proposal."""
    if not isinstance(item, dict) or set(item) != {"premises", "conclusion", "relation"}:
        raise ValueError("Invalid chain proposal keys")
    raw_premises = item["premises"]
    if not isinstance(raw_premises, list) or not 1 <= len(raw_premises) <= MAX_PREMISES:
        raise ValueError("Chain requires 1 to 6 premises")
    premises = list(dict.fromkeys(validate_concept_id(p) for p in raw_premises))
    conclusion = validate_concept_id(item["conclusion"])
    if conclusion in premises:
        raise ValueError("Chain conclusion cannot also be a premise")
    relation = item["relation"]
    if relation not in RELATIONS:
        raise ValueError("Invalid chain relation")
    return {"premises": premises, "conclusion": conclusion, "relation": relation}


def _chain_key(chain):
    return (tuple(sorted(chain["premises"])), chain["conclusion"], chain["relation"])


def _validate_stored_concept(cid, node):
    required = {"id", "name", "statement", "aliases", "created_at", "provenance"}
    if not isinstance(node, dict) or set(node) != required or node["id"] != cid:
        raise ValueError("Invalid stored concept")
    validate_concept_id(cid)
    name = clean_short_text(node["name"], 120)
    statement = clean_short_text(node["statement"], 512)
    created_at = clean_short_text(node["created_at"], 64)
    raw_aliases = node["aliases"]
    if not isinstance(raw_aliases, list) or len(raw_aliases) > MAX_ALIASES:
        raise ValueError("Invalid stored aliases")
    aliases = [clean_short_text(a, 256) for a in raw_aliases]
    raw_prov = node["provenance"]
    if not isinstance(raw_prov, list) or len(raw_prov) > MAX_PROVENANCE:
        raise ValueError("Invalid stored provenance")
    prov = [_validate_provenance_point(p) for p in raw_prov]
    return {"id": cid, "name": name, "statement": statement, "aliases": aliases, "created_at": created_at, "provenance": prov}


def _validate_stored_chain(chain, concepts):
    required = {"id", "premises", "conclusion", "relation", "created_at", "provenance"}
    if not isinstance(chain, dict) or set(chain) != required:
        raise ValueError("Invalid stored chain")
    if not isinstance(chain["id"], str) or not CHAIN_ID_RE.match(chain["id"]):
        raise ValueError("Invalid chain id")
    proposal = validate_chain_proposal({k: chain[k] for k in ("premises", "conclusion", "relation")})
    if proposal["conclusion"] not in concepts or any(p not in concepts for p in proposal["premises"]):
        raise ValueError("Chain references missing concept")
    created_at = clean_short_text(chain["created_at"], 64)
    raw_prov = chain["provenance"]
    if not isinstance(raw_prov, list) or len(raw_prov) > MAX_PROVENANCE:
        raise ValueError("Invalid chain provenance")
    prov = [_validate_provenance_point(p) for p in raw_prov]
    return {"id": chain["id"], **proposal, "created_at": created_at, "provenance": prov}


class ConceptGraphStore:
    """Serialize personal concept graph updates under the registry lock."""

    def __init__(self, registry):
        self.registry = registry
        self.path = registry.directory / "concept-graph.json"
        self.revision = None

    def _read(self):
        missing = object()
        data = read_json(self.path, MAX_GRAPH_BYTES, missing)
        if data is missing:
            return 0, {"concepts": {}, "chains": []}
        if (
            not isinstance(data, dict)
            or set(data) != {"version", "revision", "concepts", "chains"}
            or data["version"] != 1
            or type(data["revision"]) is not int
            or data["revision"] < 1
            or not isinstance(data["concepts"], dict)
            or not isinstance(data["chains"], list)
            or len(data["concepts"]) > MAX_CONCEPTS
            or len(data["chains"]) > MAX_CHAINS
        ):
            raise GraphError("The personal concept graph is invalid.")
        try:
            concepts = {cid: _validate_stored_concept(cid, node) for cid, node in data["concepts"].items()}
            chains = [_validate_stored_chain(ch, concepts) for ch in data["chains"]]
        except ValueError as error:
            raise GraphError("The personal concept graph is invalid.") from error
        keys = [_chain_key(ch) for ch in chains]
        if len(set(keys)) != len(keys):
            raise GraphError("Duplicate reasoning chain in personal concept graph.")
        return data["revision"], {"concepts": concepts, "chains": chains}

    def load(self):
        with self.registry._locked():
            self.revision, graph = self._read()
            return graph

    def merge(self, concept_proposals, chain_proposals, entry):
        """Merge validated concepts and chains using first-identity/union rules."""
        if self.revision is None:
            raise GraphError("Load the personal concept graph before updating.")
        prov_point = _validate_provenance_point({"enrollment_id": entry.identifier, "mode": entry.mode})
        validated_concepts = [validate_concept_proposal(c) for c in concept_proposals]
        validated_chains = [validate_chain_proposal(ch) for ch in chain_proposals]
        if not validated_concepts and not validated_chains:
            return False
        now = utc_now()
        try:
            with self.registry._locked():
                current, graph = self._read()
                if current != self.revision:
                    raise GraphConflict("Another session updated the personal concept graph. Reload before saving.")
                concepts = dict(graph["concepts"])
                for item in validated_concepts:
                    existing = concepts.get(item["id"])
                    if existing is None:
                        if len(concepts) >= MAX_CONCEPTS:
                            raise GraphError("Personal concept graph concept limit reached.")
                        concepts[item["id"]] = {
                            "id": item["id"],
                            "name": item["name"],
                            "statement": item["statement"],
                            "aliases": list(item["aliases"]),
                            "created_at": now,
                            "provenance": [prov_point],
                        }
                    else:
                        aliases = list(existing["aliases"])
                        for phrasing in [item["statement"], *item["aliases"]]:
                            if phrasing and phrasing != existing["statement"] and phrasing not in aliases and len(aliases) < MAX_ALIASES:
                                aliases.append(phrasing)
                        concepts[item["id"]] = {
                            **existing,
                            "aliases": aliases,
                            "provenance": _union_provenance(existing["provenance"], [prov_point]),
                        }
                chain_map = {_chain_key(ch): ch for ch in graph["chains"]}
                chains = list(graph["chains"])
                for item in validated_chains:
                    if item["conclusion"] not in concepts or any(p not in concepts for p in item["premises"]):
                        raise GraphError("Chain references an unknown concept.")
                    key = _chain_key(item)
                    if key in chain_map:
                        existing = chain_map[key]
                        updated_chain = {**existing, "provenance": _union_provenance(existing["provenance"], [prov_point])}
                        chains = [updated_chain if _chain_key(c) == key else c for c in chains]
                        chain_map[key] = updated_chain
                    else:
                        if len(chains) >= MAX_CHAINS:
                            raise GraphError("Personal concept graph chain limit reached.")
                        new_chain = {
                            "id": "ch_" + uuid.uuid4().hex[:12],
                            **item,
                            "created_at": now,
                            "provenance": [prov_point],
                        }
                        chains.append(new_chain)
                        chain_map[key] = new_chain
                next_rev = current + 1
                write_json(
                    self.path,
                    {"version": 1, "revision": next_rev, "concepts": concepts, "chains": chains},
                    MAX_GRAPH_BYTES,
                )
                self.revision = next_rev
                return True
        except GraphError:
            raise
        except (TutorError, OSError, ValueError) as error:
            raise GraphError("Could not safely update the personal concept graph.") from error

    def delete(self):
        with self.registry._locked():
            try:
                self.path.unlink()
            except FileNotFoundError:
                pass
            self.revision = 0


def filter_graph_for_entry(graph_data, identifier):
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


def search_graph(graph, query=""):
    """Case-insensitive substring or '*' wildcard search over concepts and chains."""
    term = query.strip().lower()
    concepts = graph.get("concepts", {})
    chains = graph.get("chains", [])
    matched = []
    for node in concepts.values():
        fields = [node["id"], node["name"], node["statement"], *node["aliases"]]
        if not term:
            matched.append(node)
        elif "*" in term:
            if any(fnmatch.fnmatch(field.lower(), term) for field in fields):
                matched.append(node)
        elif any(term in field.lower() for field in fields):
            matched.append(node)
    matched_ids = {node["id"] for node in matched}
    related_chains = [
        ch for ch in chains
        if ch["conclusion"] in matched_ids or any(p in matched_ids for p in ch["premises"])
    ]
    return matched, related_chains

"""Adversarial checks for a Structura architecture review (18 September 2026).

Run: python verify_review.py
Requires Python 3.10+ and only its standard library.

Two supplied source fixtures are byte-identical to the Git blobs identified
below. select_detail is imported unchanged. detail_batches is extracted by
AST unchanged, avoiding imports of the unavailable application/GPU stack.

A PASS means the stated counterexample or safer contract was reproduced.
It does NOT mean the production renderer, exporter or proposed architecture
has passed these tests, or that a real world produces every synthetic tree.
"""
from __future__ import annotations

import ast
from collections import defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import struct
import sys
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parent
COMMIT = "a302ff6000f1513da89bb8c41d79f4616a9aaa67"
EXPECTED_BLOBS = {
    "overview_model.py": "10277fea91ebc4bc1c91ce46b58cf2321e6980b7",
    "overview_batches.py": "cd0d2754cc84e16624938d3d6fd2431db8243dd1",
}


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def verify_fixtures() -> None:
    for name, expected in EXPECTED_BLOBS.items():
        data = (ROOT / name).read_bytes()
        actual = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
        require(actual == expected, f"Source fixture differs from Git blob: {name}")


def load_model():
    spec = importlib.util.spec_from_file_location("review_pinned_model", ROOT / "overview_model.py")
    require(spec is not None and spec.loader is not None, "Cannot load fixture")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def load_batch_function():
    source = ast.parse((ROOT / "overview_batches.py").read_text())
    fn = next(n for n in source.body if isinstance(n, ast.FunctionDef) and n.name == "detail_batches")
    constants = [
        n for n in source.body
        if isinstance(n, ast.Assign)
        and any(isinstance(t, ast.Name) and t.id in {"BATCH_LEVEL", "BATCH_BYTES"} for t in n.targets)
    ]
    ns = {"defaultdict": defaultdict}
    exec(compile(ast.Module(body=constants + [fn], type_ignores=[]), "pinned_detail_batches", "exec"), ns)
    return ns["detail_batches"], ns["BATCH_BYTES"]


class SyntheticTarget:
    """Keep the real selector; replace projection with prescribed error scores."""
    fov = 70.0
    excluded = ()

    @staticmethod
    def error_pixels(node) -> float:
        return node.error


def source_counterexamples(model, batches, batch_limit):
    result = {}
    tile = (4, 0, 0, 0)
    oversized = 12 * 1024**2
    produced = batches({tile: SimpleNamespace(nbytes=oversized)}, [tile])
    maximum = max(produced.values())
    require(maximum > batch_limit, "Expected an oversized singleton batch")
    result["singleton_batch_over_limit"] = {
        "limit_bytes": batch_limit, "produced_bytes": maximum,
        "scope": "real unchanged detail_batches; synthetic node cost",
    }

    # Even an unchanged selection can be repacked globally by a local size change.
    tiles = [(0, i, 0, 0) for i in range(4)]
    old_nodes = {k: SimpleNamespace(nbytes=4 * 1024**2) for k in tiles}
    new_nodes = dict(old_nodes)
    new_nodes[tiles[0]] = SimpleNamespace(nbytes=5 * 1024**2)
    old_batches, new_batches = batches(old_nodes, tiles), batches(new_nodes, tiles)
    require(not (old_batches.keys() & new_batches.keys()), "All old batch identities should disappear")
    result["local_size_change_repartitions_unchanged_selection"] = {
        "old_membership": [key[1] for key in old_batches],
        "new_membership": [key[1] for key in new_batches],
        "reused_batch_ids": len(old_batches.keys() & new_batches.keys()),
        "changed_tiles": 1,
        "scope": "real unchanged detail_batches, fixed selection, one changed size",
    }

    N = model.OverviewNode
    # A sparse hierarchy: missing octants are treated as absent from its metadata.
    # Neither OverviewNode nor select_detail requires monotone representation costs.
    r, c1, c2 = (2, 0, 0, 0), (1, 0, 0, 0), (1, 1, 0, 0)
    l1, l2 = (0, 0, 0, 0), (0, 2, 0, 0)
    nodes = {
        r: N(r, (c1, c2), 100, 6),
        c1: N(c1, (l1,), 50, 6), c2: N(c2, (l2,), 50, 6),
        l1: N(l1, (), 0, 4), l2: N(l2, (), 0, 4),
    }
    cut = model.select_detail(nodes, [r], SyntheticTarget(), budget=10)
    require(cut == (r,), "Expected selector to stop at the root")
    require(nodes[l1].nbytes + nodes[l2].nbytes <= 10, "Fine cut must fit selection budget")
    result["cost_barrier_hides_cheaper_deep_cut"] = {
        "selection_budget": 10, "root_bytes": 6, "direct_children_bytes": 12,
        "fine_cut_bytes": 8, "actual_cut": cut,
        "scope": "real selector, synthetic non-monotone costs; not a transition-memory test",
    }

    a, b = (1, 0, 0, 0), (1, 1, 0, 0)
    af, bf = (0, 0, 0, 0), (0, 2, 0, 0)
    nodes = {
        a: N(a, (af,), 100, 6), b: N(b, (bf,), 90, 4),
        af: N(af, (), 0, 8), bf: N(bf, (), 0, 2),
    }
    cut = model.select_detail(nodes, [a, b], SyntheticTarget(), budget=10)
    require(set(cut) == {a, bf}, "Expected skipped A not to be revisited")
    require(nodes[af].nbytes + nodes[bf].nbytes == 10, "All-fine cut must fit")
    result["skipped_refinement_not_revisited"] = {
        "initial_cost": 10, "actual_final_cost": sum(nodes[k].nbytes for k in cut),
        "available_all_fine_cost": 10, "actual_cut": cut,
        "scope": "real selector, synthetic non-monotone costs",
    }
    return result


def check_demand_union():
    budget, baseline = 10, 2
    required = {"view_A_detail": 6, "view_B_detail": 6}
    each_fits = all(baseline + size <= budget for size in required.values())
    all_fit = baseline + sum(required.values()) <= budget
    require(each_fits and not all_fit, "Expected local fit without global feasibility")
    return {"budget": budget, "baseline": baseline, "each_group_fits": each_fits,
            "complete_target_cost": baseline + sum(required.values())}


def check_visual_coalescing():
    # This tests ONE possible latest-only policy, not an inferred implementation.
    current = 0
    latest_only_job = None
    frozen_job = None
    accepted_latest = []
    accepted_frozen = []
    duration = 3
    for tick in range(1, 31):
        current += 1
        if latest_only_job is not None and latest_only_job[1] == tick:
            if latest_only_job[0] == current:
                accepted_latest.append(latest_only_job[0])
            latest_only_job = None
        if frozen_job is not None and frozen_job[1] == tick:
            accepted_frozen.append(frozen_job[0])
            frozen_job = None
        if latest_only_job is None:
            latest_only_job = (current, tick + duration)
        if frozen_job is None:
            frozen_job = (current, tick + duration)
    require(not accepted_latest, "Latest-only model should starve")
    require(len(accepted_frozen) == 9, "Frozen in-flight model must make progress")
    return {"ticks": 30, "build_duration_ticks": duration,
            "accepted_latest_only": len(accepted_latest),
            "accepted_frozen_targets": len(accepted_frozen),
            "scope": "toy policy comparison, no latency/performance claims"}


def check_prepared_read_set():
    # Operation: write B=paint if A=support. A is read but not written.
    before = {"A": "support", "B": "air", "unrelated": 0}
    now = dict(before, A="air")
    write_keys = {"B"}
    read_keys = {"A", "B"}
    write_validation = all(now[k] == before[k] for k in write_keys)
    read_validation = all(now[k] == before[k] for k in read_keys)
    require(write_validation and not read_validation, "Read dependency must detect stale preparation")
    unrelated_change = dict(before, unrelated=1)
    require(all(unrelated_change[k] == before[k] for k in read_keys), "Unrelated write should be admissible")
    return {"write_set_only_accepts_stale": write_validation,
            "read_set_rejects_stale": not read_validation,
            "unrelated_change_is_accepted": True}


def check_predicate_range():
    old_entities = {}
    fresh_entities = {"new_id": (5, 5, 5)}
    read_ids = set(old_entities)
    identities_unchanged = all(old_entities[k] == fresh_entities.get(k) for k in read_ids)
    old_range_epoch, new_range_epoch = 7, 8
    require(identities_unchanged and old_range_epoch != new_range_epoch,
            "Existing-entity validation must miss an insertion into an empty range")
    return {"old_entity_ids_unchanged": identities_unchanged,
            "range_version_detects_new_entity": old_range_epoch != new_range_epoch,
            "scope": "against-current semantics only; frozen-snapshot operation may intentionally omit it"}


def check_stale_pick():
    displayed = {1: "front", 2: "behind"}
    current = {2: "behind"}
    old_hit, new_hit = min(displayed), min(current)
    require(old_hit != new_hit, "Expected a different exact hit after deletion")
    safe_to_reuse_displayed_target = current.get(old_hit) == displayed[old_hit]
    require(not safe_to_reuse_displayed_target, "Displayed target must be revalidated")
    return {"displayed_hit": old_hit, "current_exact_hit": new_hit,
            "silently_retargeting_changes_user_intent": True}


def check_save_receipt():
    captured_revision, current_revision = 10, 11
    exported_revision = captured_revision
    correct_dirty = current_revision != exported_revision
    bad_saved_revision = current_revision
    bad_dirty = current_revision != bad_saved_revision
    require(correct_dirty and not bad_dirty, "Late completion must not save the current revision by implication")
    return {"exported_revision": exported_revision, "current_revision": current_revision,
            "correct_dirty": correct_dirty, "bad_completion_dirty": bad_dirty}


def check_revision_binding():
    # Revision bindings may change while the artifact inputs of one tile do not.
    tile_content = ("same-page-id", "same-border-id", "same-material-id")
    binding_1 = (1, "slice-X=5")
    binding_2 = (2, "slice-X=5")
    action_1 = hashlib.sha256(repr(tile_content).encode()).hexdigest()
    action_2 = hashlib.sha256(repr(tile_content).encode()).hexdigest()
    require(binding_1 != binding_2 and action_1 == action_2, "Separate revision binding from content identity")
    return {"different_bindings": True, "same_derivation_key": action_1 == action_2}


def check_revision_index_undo():
    # The numeric last-version<=head index describes a LINEAR history only.
    versions = {"P": [(1, "stone"), (2, "gold")], "Q": [(1, "air")]}
    def lookup(rows, key, revision):
        return max((pair for pair in rows[key] if pair[0] <= revision), key=lambda pair: pair[0])[1]
    # Undo by moving Head from 2 to 1, followed by a new edit of Q at revision 3.
    versions["Q"].append((3, "wood"))
    leaked = lookup(versions, "P", 3)
    require(leaked == "gold", "Expected the discarded branch to leak through numeric lookup")
    # Undo as a new inverse commit instead of a head reset.
    linear = {"P": [(1, "stone"), (2, "gold"), (3, "stone")],
              "Q": [(1, "air"), (4, "wood")]}
    preserved = lookup(linear, "P", 4)
    require(preserved == "stone", "Linear inverse commit must preserve Undo")
    return {"head_rewind_then_new_edit_leaks": leaked,
            "inverse_commit_preserves": preserved,
            "scope": "conditional on choosing a numeric revision index without branch ancestry"}


def check_float_origin():
    def f32(x):
        return struct.unpack("f", struct.pack("f", x))[0]
    origin, position = 2**24, 2**24 + 1
    late_subtraction = f32(position) - f32(origin)
    early_subtraction = f32(position - origin)
    require(late_subtraction == 0 and early_subtraction == 1, "Expected float32 world-position cancellation")
    return {"origin": origin, "wrong_delta_after_conversion": late_subtraction,
            "correct_delta_before_conversion": early_subtraction}


def main():
    verify_fixtures()
    model = load_model()
    batch_fn, limit = load_batch_function()
    result = {
        "status": "PASS_COUNTEREXAMPLES_REPRODUCED",
        "source_commit": COMMIT,
        "verified_git_blobs": EXPECTED_BLOBS,
        "source_function_checks": source_counterexamples(model, batch_fn, limit),
        "architecture_models": {
            "local_fit_is_not_global_fit": check_demand_union(),
            "latest_only_publication_starvation": check_visual_coalescing(),
            "prepared_edit_read_set": check_prepared_read_set(),
            "range_predicate_phantom": check_predicate_range(),
            "exact_picking_can_retarget": check_stale_pick(),
            "save_receipt_revision": check_save_receipt(),
            "revision_binding_vs_artifact_identity": check_revision_binding(),
            "camera_relative_precision": check_float_origin(),
            "revision_index_requires_linear_undo": check_revision_index_undo(),
        },
        "not_tested": ["real world inputs", "GPU/VTK", "Minecraft writer", "mixed-LOD seams", "frame time"],
    }
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

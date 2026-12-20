# Bounded verification — tutor mode admission

Property: Only a valid, explicitly enrolled folder can start a managed tutor. Enroll can only create a missing record, mode can only switch an existing record, and remove can only delete an existing record. No failed transition changes the current enrollment. An admitted session's mode remains the original mode even after a later switch or removal.

## Method and scope

Run `python3 -B -m unittest discover -s learning/tests -p 'test_mode_traces.py' -v` from the kit root. The checker executes all `6^4 = 1,296` operation traces of length four against the actual `Registry`, including invalid duplicate enrollment, switch/removal without enrollment, launch without enrollment, human switching and removing after admission. It compares each return/refusal and persisted mode to an independently stated reference transition table. It checks every previously admitted session remains pinned after each action.

| Reference action | Real implementation |
|---|---|
| `enroll-learn`, `enroll-repo` | [`Registry.enroll`](tutor/enrollment.py#L169) with `replace=False`; explicit mode and physical folder identity absence check under lock |
| `switch-learn`, `switch-repo` | [`Registry.enroll`](tutor/enrollment.py#L169) with `replace=True`; existing record check under lock |
| `remove` | [`Registry.unenroll`](tutor/enrollment.py#L199); exact enrollment required under lock |
| `launch` | [`Registry.resolve`](tutor/enrollment.py#L210); selected physical ancestor, filesystem identity and frozen returned `Enrollment` |

The independent test oracle assumes one canonical folder and sequential trusted administrative actions. Atomic lock behavior and concurrent distinct enrollment are tested separately in `test_runtime.py`; the complete filesystem/OS state space and arbitrary interleavings are not modeled. Path boundary, no-tool API request shape, untrusted response admission and normal install isolation have direct tests there. No proof of semantic answer policy, external CLI isolation or third-party service behavior is implied.

## Mutation evidence

Copied the module to a disposable temporary folder, changed the guard `if replace != (selected is not None):` to `if False:`, and reran the checker on that copy. It returned exit 1 on trace `(enroll-learn, enroll-learn, enroll-learn, enroll-learn)` because the duplicate operation unexpectedly succeeded. The real code passed all traces. No product files were mutated.

Formal-verify tool choice: no TLC/JVM or SMT verifier was available on the machine, and the repo has no such dependency. This finite exhaustive implementation check uses the standard library and real locked storage operations instead of a detached abstract proof. Its bound is explicit; rerun after changes to `tutor/enrollment.py` or the mode admission contract and repeat a disposable mutation. See the local verification handoff for the last checked commit.

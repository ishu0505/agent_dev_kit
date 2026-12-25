---
id: D-006
status: accepted
date: 2026-12-25
supersedes: D-003, D-004, D-005
source_paths: []
---

# D-006: Move the learning tutor to the separate pair-tutor repo

- **Decision:** This kit no longer holds the tutor with its `pair-build` and `learn-repo` modes. The next tutor is built in [pair-tutor](https://github.com/ishu0505/pair-tutor), which keeps a copy of the old one. The kit's own learning skills (`learning-docs`, `force-learn`, `force-learn-deep`) stay.
- **Why:** The user wants this repo to hold only what they use for coding. The tutor is a separate product with its own server, screens and releases.
- **Rejected:** Keeping the old tutor here until the new one is ready; the copy in pair-tutor still runs.
- **Evidence:** Before removal, each tracked tutor file was compared with its pushed copy. Only the module's `CLAUDE.md` pointer was left out.
- **Reverse if:** The tutor must share code with the kit's scripts or installer.
- **Open:** none.

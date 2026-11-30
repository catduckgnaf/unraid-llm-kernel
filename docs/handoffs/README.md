# Handoffs

Each file is a complete brief for one pull request. Give an agent the repo and one of these, and it should need nothing else. Every brief has the same sections: **Goal**, **Context**, **Inputs**, **Steps**, **Checks**, **Done when**, **Don'ts**.

| # | Brief | Needs | Touches a live server? |
|---|---|---|---|
| 01 | [Repo hygiene and quieter upstream watch](01-repo-hygiene-and-watch.md) | nothing | no |
| 02 | [7.4.1 kernel](02-kernel-7.4.1.md) | 01 is nice to have first, not required | no (CI only) |
| 03 | [NVIDIA open-module packs](03-nvidia-module-packs.md) | 02 | no (CI). The L2 test is in 04. |
| 04 | [Validation runbook and boot tests](04-validation-runbook.md) | 02 (03 for NVIDIA) | **yes, owner present** |
| 05 | [inferzero follow-ups on P2P](05-inferzero-followups.md) | the kernel booted | yes (GPU runs) |
| 06 | [The Unraid plugin](06-unraid-plugin.md) | 02, 03, 04 | VM first, then owner-approved |

When a brief is done, update [../ROADMAP.md](../ROADMAP.md) (the Status table and Decisions) in the same PR.

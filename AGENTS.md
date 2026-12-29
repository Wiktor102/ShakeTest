# Working on vmlab

To *use* or *set up* the lab, read [the skill](skills/windows-vm-lab/SKILL.md). This page is for changing its code.

| Path | What it is |
| --- | --- |
| `bin/` | Starts `src/vmlab.ps1` from cmd, PowerShell and Git Bash |
| `src/vmlab.ps1` | Every command |
| `src/setup.ps1` | `vmlab setup` and `vmlab uninstall` |
| `src/enable-hyperv.ps1` | The only part that runs as administrator |
| `src/hyperv.ps1`, `src/virtualbox.ps1` | The two backends. They define the same functions |
| `src/guest/` | Runs inside the VM while Windows is being installed |
| `tests/smoke.ps1` | Tests every command in a real VM |

- Everything must work in Windows PowerShell 5.1 and PowerShell 7. Keep scripts ASCII.
- Keep it small. Before you add an option, check that a default can't do the job.
- Never touch a VM, disk or setting that vmlab didn't create. Find VMs only by the ID in their `vm.json`.
- After a change, run `powershell -File tests\smoke.ps1`. After a change in `src/guest/`, run `vmlab setup -Rebuild` first.

---
name: windows-vm-lab
description: Test Windows apps, installers and scripts in a clean, disposable Windows 11 VM with the vmlab command, including looking at the screen and clicking. Use when something must be checked on real or clean Windows, needs administrator rights or a UAC prompt, or should not run on the user's own PC or desktop.
---

# Windows VM lab

Run `vmlab status`. If the command is missing or the lab is not set up, see [Setup](#setup). `vmlab help` lists every command.

## Test something

```
vmlab new                                    # prints the VM's name, used as <vm> below
vmlab copy .\app.exe <vm>:C:\test\app.exe
vmlab start <vm> C:\test\app.exe             # opens it on the VM's desktop, as a normal user
vmlab screenshot <vm> app.png                # then look at the picture
vmlab remove <vm>                            # always, also after a failed test
```

- `exec` runs PowerShell as administrator and off screen. Use it for silent installs, files, the registry and logs. Windows opened by `exec` are invisible, so open apps with `start`.
- `exec` returns the exit code of the command. For quotes or several lines, use `-File script.ps1`, or pipe the script into `vmlab exec <vm> -Stdin`.
- Other agents may use the lab too. Only remove VMs you created.

## Look and click

Use Cua Driver for apps. It reads text and buttons, takes pictures, and works on covered windows:

```
vmlab cua <vm> list_windows                  # gives pid and window_id
vmlab cua <vm> get_window_state '{"pid":1,"window_id":2}' -Out app.png
vmlab cua <vm> click '{"pid":1,"window_id":2,"element_token":"s00000001:35"}'
vmlab cua <vm> describe click                # the parameters of a tool
```

`element_token` is the `snapshot_id` from `get_window_state`, a colon, and the `[35]` in front of the control. To click a point on `app.png` instead, pass `"x"` and `"y"`. If your shell removes the quotes from JSON, pipe it in and use `-Stdin`.

Use the VM's own screen for everything else, such as UAC prompts, the sign-in screen, or an app that Cua Driver can't click:

```
vmlab screenshot <vm> screen.png
vmlab click <vm> 720 450                     # a point on that screenshot
vmlab key <vm> alt+y                         # approves a UAC prompt
vmlab type <vm> "some text"                  # goes to the window in front
```

A new window can open behind others. Before typing, run `vmlab cua <vm> bring_to_front '{"pid":1,"window_id":2}'`.

If the VM stops answering, `vmlab restart <vm>` rescues it.

Take a new screenshot after each action. A window can need a second to change.

## Setup

1. Find the lab's folder: this skill is in `<lab>\skills\windows-vm-lab` (the skill folder may be a link).
2. Tell the user: setup downloads 7 GB, takes 30-60 minutes, needs 40 GB of disk space, and shows an administrator prompt if it uses Hyper-V. If Hyper-V was off, they also have to restart Windows and approve a second prompt.
3. Run `<lab>\bin\vmlab.cmd setup` in the background. It is safe to run again after a failure.

# ShakeTest

Real, disposable Windows 11 VMs for AI agents. An agent gets a clean PC, installs and runs your app in it, looks at the screen, clicks, types, and throws the PC away.

- **One command, `vmlab`**, for agents and people.
- **Hyper-V** on Windows Pro, **VirtualBox** on Windows Home. The commands are the same, but Hyper-V is about twice as fast.
- **Sees and clicks.** [Cua Driver](https://github.com/trycua/cua) reads and controls app windows. Screenshots, clicks and keys sent through the VM itself also reach UAC prompts and the sign-in screen.
- **Never on your desktop.** VMs run in the background and don't touch your mouse, keyboard or clipboard.

## Getting started

You need Windows 10 or 11 with virtualization enabled, 16 GB of memory and 40 GB of free disk space. On Windows Home, first run `winget install Oracle.VirtualBox --source winget`.

1. Get the code and keep it somewhere permanent:

   ```
   git clone --branch v0.1.0 https://github.com/Wiktor102/ShakeTest
   cd ShakeTest
   ```

2. Set it up. This downloads Windows from Microsoft (7 GB) and installs it once, which takes 30-60 minutes:

   ```
   bin\vmlab.cmd setup
   ```

   With Hyper-V, approve the administrator prompt. If setup asks you to restart Windows, do that, run it again and approve one more.

3. Try it:

   ```
   vmlab new demo
   vmlab start demo notepad
   vmlab screenshot demo
   vmlab remove demo
   ```

Setup also installs a [skill](skills/windows-vm-lab/SKILL.md) for coding agents. Now you can ask yours: *"Test the installer in a Windows VM."*

An agent can do the setup as well. Tell it: *"Set up the Windows VM lab in this folder."*

## Commands

`vmlab help` lists them all. The ones you need most:

| Command | What it does |
| --- | --- |
| `vmlab new myvm` | Creates a clean VM |
| `vmlab copy app.exe myvm:C:\test\app.exe` | Copies files in, or out |
| `vmlab exec myvm "Get-ChildItem C:\test"` | Runs PowerShell as administrator, off screen |
| `vmlab start myvm C:\test\app.exe` | Opens a program on the VM's desktop, as a normal user |
| `vmlab screenshot myvm` | Saves what is on the screen |
| `vmlab cua myvm list_windows` | Finds, reads and controls app windows |
| `vmlab click myvm 720 450` / `vmlab key myvm alt+y` | Clicks and presses keys, also in UAC prompts |
| `vmlab open myvm` | Lets you watch |
| `vmlab remove myvm` | Deletes the VM |

## Good to know

- **Windows license.** VMs use Microsoft's free Windows 11 Enterprise evaluation, which is for testing only and expires after 90 days. `vmlab setup -Rebuild` installs a fresh one. Nothing from Windows is included in this repository.
- **The VMs are not a malware sandbox.** They have internet access and a known password (`vmlab` / `vmlab`), but only this PC can reach them.
- **Antivirus.** Some antivirus programs distrust scripts that control Windows. If yours removes a file from this folder, look at the file, then restore it and allow it.
- **Frozen VM.** `vmlab restart myvm` turns it off and on if Windows doesn't answer.
- **Where things are.** VMs live in `%LOCALAPPDATA%\vmlab`. Pick another folder with `vmlab setup -Data D:\vmlab`.
- **Uninstall.** Run `vmlab uninstall`.

## License

The [MIT License](LICENSE) covers all original work in this repository except the [website](site/) and the ShakeTest name, logo, and other branding. All rights reserved for the website and branding.

Third-party materials retain their own licenses.

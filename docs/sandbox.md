# Before you run it: the sandbox

- [The built-in virtual machine](#the-built-in-virtual-machine)
- [How a run works](#how-a-run-works)
- [Why not a VS Code dev container](#why-not-a-vs-code-dev-container)
- [Container tools](#container-tools)

GitStrip removes what runs **by itself**. The project's own code — and the packages `npm install` downloads — still run when you start it, and in fake interviews that is where the malware usually is. **Try It in a Sandbox…** (on the result screen, or *File ▸ Try a Project in a Sandbox…*) runs the project inside a Linux virtual machine or container instead.

## The built-in virtual machine

- **Built in (macOS 26 or later): nothing to install.** GitStrip's helper, `gitstrip-vm` (inside the app, in `Contents/Helpers`), starts a new Linux virtual machine for each run with Apple's [Containerization](https://github.com/apple/containerization) framework. The machine has its own Linux kernel, so even a kernel exploit in the project's code stays inside it. The first run downloads a Linux kernel (reused from Apple's `container` tool if that is installed, otherwise taken from the [Kata Containers 4.3.1 release](https://github.com/kata-containers/kata-containers/releases/tag/4.3.1), which is a 676 MB download), a small init image from Apple and the image you chose, all checked against pinned checksums. Later runs start in about a second. They live in `~/Library/Application Support/GitStrip/VM/`. The machine gets its own address on a private network that only this Mac can reach, such as `192.168.64.2`, and GitStrip links to the project's web server there. The helper is the only part of GitStrip with an entitlement, `com.apple.security.virtualization`.

## How a run works

- GitStrip copies the cleaned project into `~/Library/Application Support/GitStrip/Sandboxes/<name>-<date>/project`. You type a command — it suggests one from the project, such as `npm install && npm start` — and GitStrip runs it **inside** the container and shows the output in its own window, with a field for answering prompts and a Stop button. It runs the container tool directly, so it does not depend on Terminal or on your shell's start-up files.
- For an interactive shell, *More ▸ Copy Command for an Interactive Shell* gives a command to paste into any terminal; it runs `start-sandbox.command`, written next to the project copy.
- The container sees only that copy. It does not get your home folder, keychain, SSH agent, git credentials, `.gitconfig`, environment variables, browsers or wallets. It runs as an unprivileged user with every Linux capability dropped and limits on memory and CPU; with Docker and Podman also `no-new-privileges` and a process limit. Apple's `container` tool (1.x; older versions lack these flags and run without them) runs each container in its own lightweight virtual machine.
- With a container tool, common development ports (3000, 4200, 5000, 5173, 8000, 8080) are published on **127.0.0.1 only**, so you can open the app in your browser but nobody on your network can reach it. Ports already in use on the Mac are skipped. The built-in sandbox's machine has its own address on a network only this Mac can reach, so nothing is published and no port can clash.
- Internet access is on by default (needed for `npm install`) and can be switched off (all three tools; very old versions of Apple's tool cannot). With it on, malicious code can still download more code and contact its owners, but it finds nothing of yours to steal.
- Each run gets a new container, deleted when the command ends or you press Stop (or type `exit` in an interactive shell). Code in the container can change the project copy, so when a run ends GitStrip checks the copy again and removes any git hooks, git config commands, editor or AI-assistant settings and other auto-run files the project wrote into it (node_modules and executable bits are left, so the next run still works). *Show Sandbox Folder* re-checks first too. Still treat the copy as untrusted: its code is whatever the project left there.
- Images: Node.js LTS (which also has Python 3 and git), Python, Go, Ruby, PHP with Composer.

## Why not a VS Code dev container

This is deliberately **not** a VS Code dev container. A dev container is a container described by `.devcontainer/devcontainer.json` that VS Code opens the project inside — but VS Code forwards your git credentials, SSH agent and `.gitconfig` into it by default, which is exactly what interview malware is after.

## Container tools

On macOS 14 and 15 (and if you prefer one), GitStrip uses a container tool instead: [Apple's `container`](https://github.com/apple/container/releases) (recommended on Apple silicon), [Docker Desktop](https://www.docker.com/products/docker-desktop/), [OrbStack](https://orbstack.dev), [Podman Desktop](https://podman-desktop.io) or [Colima](https://github.com/abiosoft/colima). With Homebrew, `brew install container` or `brew install podman` is enough: GitStrip starts Apple's container service (and installs its kernel) or creates and starts the Podman machine itself on first use. GitStrip finds whichever is installed. With none, it explains the options and suggests a cloud development environment with none of your accounts signed in, or a throwaway virtual machine — it never falls back to running the project on the Mac.

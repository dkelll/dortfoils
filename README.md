# dev-env

Personal dotfiles and tooling. `./dev-env` copies `.config`, `.local` and `.kiro` into place (`.kiro` goes through `.local/scripts/kiro-sync`).

## Kiro

The Kiro setup for Salesforce story work (agents, steering, hooks, scripts) has its own docs:

- [docs/kiro-usage.md](docs/kiro-usage.md): scope, agents, every command and its options
- [docs/kiro-workflow.md](docs/kiro-workflow.md): the story flow, and what blocks and how to unblock it
- [docs/kiro-handoff.md](docs/kiro-handoff.md): briefing for a new session

Quick start: `./dev-env`, then `kiro-cli chat --agent sf-agent`.

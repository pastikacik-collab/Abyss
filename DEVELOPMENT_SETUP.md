# Game Development Environment Guide

This guide proposes a practical setup for a solo developer building a PC multiplayer game in Godot 4. It aims to catch broken scenes and scripts early, keep project history recoverable, and use AI for review without handing it unchecked control.

## Current project state

The folder currently contains `GameIdea.txt`. It does not yet contain a Godot `project.godot` file or a Git repository, so GitHub Actions and game tests cannot run until the project is created and pushed to GitHub. Start with the small foundation below, then add automation as each check becomes real.

## 1. Install and pin the tools

- Install the current Godot 4.7 stable patch from the [official Godot download archive](https://godotengine.org/download/archive/). On 2 December 2026, the latest 4.7 patch listed is 4.7.2. Use the same exact patch on your development PC and in CI, and upgrade deliberately after checking the project.
- Install Git for Windows and VS Code. Keep Godot as the scene and project settings editor; use VS Code for scripts, notes, diffs, and AI-assisted code work.
- Install the VS Code Godot Tools extension if you want GDScript completion, diagnostics, and editor integration. Configure its Godot executable path if VS Code does not find it automatically.
- Keep a simple `README.md` with the chosen Godot version, how to open the project, and the local check command.

Godot's official CLI supports headless editor/import runs, script parsing, and command-line exports. See the [Godot command-line guide](https://docs.godotengine.org/en/stable/tutorials/editor/command_line_tutorial.html).

## 2. Create the project and source control

1. Create a Godot project in this folder and commit the generated `project.godot`.
2. In Godot, choose **Project → Version Control → Generate Version Control Metadata**. This creates a Godot-aware `.gitignore` and `.gitattributes`. Ensure `.godot/` cache data is ignored; keep source scenes, scripts, project settings, import sidecar `.import` files, and assets under version control. Godot describes this setup in its [version control guide](https://docs.godotengine.org/en/stable/tutorials/best_practices/version_control_systems.html).
3. Initialize Git, make an initial commit, create a private GitHub repository, and push the project. Make a backup before large engine upgrades or broad asset changes.
4. Use short branches for meaningful changes, for example `feature/player-movement` or `fix/loot-duplication`. Keep commits focused and use clear messages such as `Add basic weapon firing`.
5. Use Git LFS for large binary source assets such as high-resolution textures, audio, and source art when they make normal Git history too large. Do not put generated `.godot/` cache files or exported builds in Git.

Suggested early project layout:

```text
project.godot
README.md
GameIdea.txt
DEVELOPMENT_SETUP.md
AGENTS.md
scenes/
scripts/
tests/
assets/
docs/
scripts/verify.ps1
.github/workflows/validate.yml
```

## 3. Make local checks repeatable

Create `scripts/verify.ps1` as the one local command that runs the same fast checks as CI. Start with Godot import/editor validation; add script linting and unit tests after those tools and tests exist. Then run `./scripts/verify.ps1` before commits.

Example initial PowerShell checks (run from the project root):

```powershell
$ErrorActionPreference = 'Stop'

# Import project assets and load the editor headlessly. This is a useful
# smoke check, but it does not replace gameplay or multiplayer tests.
godot --headless --path . --editor --quit
if ($LASTEXITCODE -ne 0) { throw 'Godot project import/editor check failed.' }

# Optional: parse individual GDScript files. Add this once scripts exist.
Get-ChildItem -Path scripts -Filter *.gd -Recurse -ErrorAction SilentlyContinue |
    ForEach-Object {
        godot --headless --path . --check-only --script $_.FullName
        if ($LASTEXITCODE -ne 0) { throw "GDScript parse failed: $($_.FullName)" }
    }

# Add the GdUnit4 runner here after installing and configuring the addon.
```

For project tests, start with [GdUnit4](https://github.com/godot-gdunit-labs/gdUnit4), a Godot 4 testing framework for GDScript and C#. Put deterministic tests under `tests/`. Test gameplay rules that can be isolated from graphics first: damage, ammunition, inventory capacity, extraction eligibility, safe-slot rules, and server-side validation. Add scene/integration tests for joining, reviving, looting, and extraction as those features arrive. Keep a short manual multiplayer test checklist too; automated tests cannot establish that netcode feels fair under latency.

Avoid adding dozens of tests before the code has stable seams. A useful early baseline is: project opens headlessly, scripts parse, core rules have unit tests, and a short manual checklist covers launching two clients and checking the server's authoritative result.

## 4. Add GitHub Actions validation

Create `.github/workflows/validate.yml` once the Godot project exists. Run it on pushes and pull requests. Begin with headless project validation and the local test runner; add export jobs only when an export preset is checked in and can be built reliably.

Starter example for a GDScript project (update the patch when you intentionally upgrade Godot):

```yaml
name: Validate

on:
  push:
    branches: [main]
  pull_request:
  workflow_dispatch:

permissions:
  contents: read

jobs:
  godot:
    runs-on: ubuntu-latest
    steps:
      - name: Check out source
        uses: actions/checkout@v4

      - name: Install Godot
        uses: chickensoft-games/setup-godot@v2
        with:
          version: 4.7.2

      - name: Import and validate project
        run: godot --headless --path . --editor --quit

      # Uncomment after adding the test addon and a stable CLI test command.
      # - name: Run game tests
      #   run: <your GdUnit4 runner command>
```

This is a starter, not a fully locked production workflow. Before relying on it, pin third-party Actions to verified full commit SHAs (or adopt GitHub's Actions dependency lockfile feature), and update those pins deliberately. GitHub explains [workflow permissions and syntax](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax) and [locking workflow dependencies](https://docs.github.com/en/actions/concepts/security/workflow-dependency-lockfiles). Keep `GITHUB_TOKEN` permissions minimal and do not expose secrets to code from untrusted pull requests.

When the workflow is stable, enable branch protection for `main`: require the validation check to pass, require a pull request before merging, and block force pushes. As a solo developer, you can review your own pull request; the value is the clean diff, repeatable checks, and recovery point.

## 5. Keep code reviews small and useful

- Prefer a small change that can be understood in one sitting. Avoid combining a gameplay feature, a large asset import, and unrelated cleanup in the same change.
- For every pull request, describe the player-visible behavior, the important implementation decisions, the checks run, and anything that still needs a manual test.
- Review the diff yourself before merging. Check for accidental `.godot/` files, secrets, unrelated scene changes, unsafe multiplayer assumptions, and changes you cannot explain.
- Review multiplayer code with a trust boundary in mind: clients request actions; the server validates ownership, distance, timing, inventory, and results. Do not trust client-reported hits, item ownership, extraction success, or rewards.
- Keep an issue list or project board for bugs and the next small task. Record design decisions in `docs/decisions/` when they affect networking, saves, combat, or persistence.

## 6. Use AI agents as reviewers and assistants

Add an `AGENTS.md` in the project root to give coding assistants stable project rules. For example:

```markdown
# Project guidance for coding agents

- Use the project's pinned Godot version and GDScript conventions.
- Read the relevant scene and scripts before suggesting changes.
- Keep changes limited to the requested task; do not refactor unrelated files.
- Treat the server as authoritative. Never accept client claims about hits,
  inventory, extraction, or rewards without server validation.
- Add or update tests for gameplay rules when a testable change is made.
- Do not add plugins, dependencies, online services, or new permissions without
  explaining why they are needed.
- Do not commit, merge, publish, or change remote settings unless explicitly
  asked. Report commands run and any checks not run.
```

Good AI uses:

- Ask for a read-only review of a focused diff and request findings by severity, with file and line references. Ask it to look for logic errors, missing edge cases, multiplayer authority mistakes, save/load risks, and missing tests.
- Ask a separate reviewer agent to inspect an implementation after the authoring agent finishes. Provide both agents the same task and constraints, but tell the reviewer not to edit files. This is useful as a second opinion; you remain the final reviewer.
- Ask AI to turn a feature into acceptance criteria, test cases, a manual test checklist, or a small implementation plan before asking for code.
- Ask it to explain unfamiliar GDScript or a diff. Do not merge code you cannot explain or verify in Godot.
- Keep AI focused on a small task. Have it list assumptions and expected files before editing, then inspect every changed file and run the local checks yourself.

Avoid giving an AI agent broad unattended access to GitHub secrets, production services, release publishing, or destructive project cleanup. Do not let an AI reviewer approve and merge its own change. AI review can miss engine-specific issues, so use it as an additional review pass rather than a replacement for tests and human judgment.

## 7. Recommended rollout

1. Create the Godot project, README, Git metadata, and first GitHub backup.
2. Add the local PowerShell validation script and run it manually.
3. Add the GitHub Actions validation workflow and make its check required on `main`.
4. Add GdUnit4 and tests for the first isolated gameplay rules.
5. Use focused pull requests and AI review prompts as the codebase grows.
6. Add export automation, asset checks, multiplayer integration tests, and release builds only when the project needs them.

## References

- [Godot 4.7.2 download](https://godotengine.org/download/archive/4.7-stable/)
- [Godot command-line guide](https://docs.godotengine.org/en/stable/tutorials/editor/command_line_tutorial.html)
- [Godot version control guide](https://docs.godotengine.org/en/stable/tutorials/best_practices/version_control_systems.html)
- [GdUnit4](https://github.com/godot-gdunit-labs/gdUnit4)
- [Godot setup action](https://github.com/chickensoft-games/setup-godot)
- [GitHub Actions workflow permissions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)
- [GitHub Actions dependency lockfiles](https://docs.github.com/en/actions/concepts/security/workflow-dependency-lockfiles)

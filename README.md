# skillctl

Per-project skills for Claude Code, managed like virtual environments.

Claude Code loads every skill in `~/.claude/skills/` into every project. Each loaded skill costs context, even in projects that never use it. skillctl keeps one real copy of each skill in a library that Claude Code does not read, and links only the skills a project needs into that project's `.claude/skills/`.

- One library copy per skill, in `~/.agents/skills/`.
- Per-project symlinks: `./.claude/skills/<name>` points to `~/.agents/skills/<name>`.
- No skill symlinks in the global `~/.claude/skills/`, so no global context cost.

It wraps the third-party installer CLI `npx skills` (from the `vercel-labs/skills` project) for installing and removing skills.

## Requirements

- bash 4 or newer
- Node.js, for `npx skills` (only needed by `install` and `uninstall`)
- Claude Code, which reads skills from a project's `.claude/skills/`

## Install

```sh
git clone https://github.com/raafehmd/skillctl.git
ln -s "$PWD/skillctl/bin/skillctl" ~/.local/bin/skillctl
```

Make sure `~/.local/bin` is on your `PATH`. To update later, run `git pull` in the clone; the symlink picks up the change.

## Layout

```
~/.agents/skills/              library: one real copy of each skill
    impeccable/SKILL.md
    animate/SKILL.md
    ...
~/.claude/skills/              global: loaded in every project, keep it free of skills
    synced/                    owned by claude.ai sync, never touched
~/projects/my-app/
    .claude/skills/
        impeccable -> ~/.agents/skills/impeccable
```

## Usage

```
skillctl install <repo> [npx args]   npx skills add <repo> -g, then prune global symlinks
skillctl prune [--dry-run]           remove library symlinks from ~/.claude/skills (keeps synced/)
skillctl add <name>...               link library skills into this project
skillctl remove <name>...            unlink skills from this project (library untouched)
skillctl uninstall <name>... [-y]    delete from library (asks first), unlink here, warn about other projects
skillctl list                        show library skills, project links, global leftovers
skillctl help                        show this help
```

### install

Runs `npx --yes skills add <repo> [npx args] -g`, then `prune`. Extra arguments go to `npx skills add` unchanged.

```sh
skillctl install owner/skills-repo
skillctl install owner/skills-repo --skill impeccable
```

### prune

Cleans `~/.claude/skills/` so it holds no skills:

- deletes symlinks that point into the library;
- moves real skill directories (those with a `SKILL.md`) into the library, if the library has no skill of that name;
- leaves a real copy in place and prints a warning if the library already has that name. Resolve it by hand.

`--dry-run` prints what it would do and changes nothing. Any other argument is an error.

```sh
skillctl prune --dry-run
skillctl prune
```

### add

Links library skills into the current project. Creates `.claude/skills/` if needed. Inside a git repo it adds `.claude/skills/` to `.git/info/exclude` once, so the links are not committed. Running it again for a linked skill does nothing. A real file or directory already at the link path is left alone and reported as an error.

```sh
cd ~/projects/my-app
skillctl add impeccable animate
```

### remove

Deletes the project symlink only. The library copy stays. Refuses to delete anything that is not a symlink.

```sh
skillctl remove animate
```

### uninstall

Deletes a skill from the library for good:

1. lists other projects under `SKILLCTL_PROJECTS` that still link it (those links will dangle);
2. asks `[y/N]`, unless `-y` is given;
3. removes this project's link;
4. runs `npx --yes skills remove <name> -g -y`;
5. deletes the library copy if the installer left it.

Without `-y` it needs a terminal. In scripts, pass `-y`.

```sh
skillctl uninstall animate
skillctl uninstall animate -y
```

### list

```sh
skillctl list
```

```
linked in /path/to/my-app (1):
  impeccable

available in library (1):
  animate
```

Also shows `broken links` (project links whose target is gone) and `global leftovers` (skills in `~/.claude/skills/` that `prune` would handle), when there are any.

## Typical flow

```sh
skillctl install owner/skills-repo   # skill lands in the library
cd ~/projects/my-app
skillctl add impeccable              # link it into this project
```

Then restart Claude Code in that project so it loads the new link.

## Environment variables

| Variable            | Default            | Used for                                  |
|---------------------|--------------------|-------------------------------------------|
| `SKILLCTL_LIB`      | `~/.agents/skills` | the library                               |
| `SKILLCTL_GLOBAL`   | `~/.claude/skills` | the global folder `prune` cleans          |
| `SKILLCTL_PROJECTS` | `~/projects`       | where `uninstall` looks for other links   |

## What it deletes, and what it never touches

Deletes:

- `prune`: symlinks in the global folder that point into the library. Real copies are moved, not deleted.
- `remove`: the project symlink.
- `uninstall`: the project symlink and the library copy, after asking (or with `-y`).

Never touches:

- `~/.claude/skills/synced/`, which belongs to claude.ai sync.
- Claude Code plugins.
- Anything in a project's `.claude/skills/` that is not a symlink.
- Links in other projects. `uninstall` only lists them.

## Caveats

- Tested on Linux and WSL only.
- `install` and `uninstall` depend on the current flags of the `skills` CLI (`add -g`, `remove -g -y`). If those change, these commands may break.
- `npx skills add` with `-a claude-code` writes a real copy into `~/.claude/skills/` instead of a symlink to the library. That copy would load in every project. `prune` (run by `install`) moves it into the library to fix this.
- Claude Code reads skills at startup. Restart it after `add` or `remove`.

## Tests

```sh
test/run.sh
```

Plain bash, no dependencies. It builds a throwaway `HOME` with `mktemp -d`, a fake library and a stub `npx`, runs every subcommand against it, prints PASS or FAIL per case and exits non-zero on any failure. It refuses to run if any path points outside the sandbox.

## License

MIT. See [LICENSE](LICENSE).

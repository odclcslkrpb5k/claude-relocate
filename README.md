# Relocate

A Claude Code plugin that moves a project, and the session working on it, to another machine.

The session being moved runs the skill on itself. It decides what is worth copying and writes a handoff
note. A script copies the project, verifies every file and starts a replacement session on the other
machine. The replacement checks that it can build and test, and says so. Only then, and only after you
approve an exact list, does the original delete its copy.

## Install

    /plugin marketplace add odclcslkrpb5k/claude-relocate
    /plugin install relocate@relocate

Then, in the session you want to move:

    /relocate:relocate my-server

**Here** you need `ssh`, `rsync`, `git` and GNU tools. **There** you need the same, plus `screen` and a
logged-in `claude`. SSH must work without a password from here to there. Linux only.

## What stops it losing your work

These are checks in the script, not instructions to Claude:

- Files are hashed on both sides before the copy is put in place. A failed copy leaves nothing behind.
- A folder can be skipped only if git ignores it and nothing in it is tracked. Skipped folders that aren't
  recognised build output (Cargo, `node_modules`, Python virtualenvs) are called out before the copy, and
  again as `ONLY COPY` before deletion.
- Deletion is refused unless the replacement session has confirmed this particular move, every branch, tag
  and stash commit here exists there, nothing here changed since the copy, and nothing else is running in
  the folder.
- Approval is tied to the exact list you saw. If the list changes, the code stops working.
- Docker items are deleted only by name, never by pruning, and never by force. Volumes are marked.
- Claude's own history for the project is copied, not moved.

What it can't check: whether the replacement session really tested things before saying it was ready, and
whether a folder Claude chose to skip mattered. That is why you see the list. `--park` renames the project
instead of deleting it.

## Limits

- You must attach to the new session once, to trust the folder. The plugin doesn't bypass that.
- Docker volumes, databases and system packages aren't moved. The handoff note should cover them.
- Projects must be inside your home directory, and go to the same place under it on the other machine.
- A background agent can stop itself at the end. An ordinary session has to ask you to close it.

## Moving back

Run it from the other machine. Conversations are replaced by the newer copy, with the replaced files kept
in `~/.claude/relocate-backups`. If memory files differ, the new session is asked to merge them.

## Test

    test/run.sh

The other machine is simulated with a second home directory, so no network or Docker is needed.

## License

MIT.

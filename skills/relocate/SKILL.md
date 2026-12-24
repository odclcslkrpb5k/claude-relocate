---
name: relocate
description: Move this project and this Claude Code session to another machine over SSH, confirm the replacement session has everything, then clean up here. Run from the session that is being moved.
argument-hint: "[host]"
disable-model-invocation: true
---

# Relocate this session

You are moving this project, and yourself, to: **$ARGUMENTS** (if that's blank, ask which host).

The script does the copying, checking and deleting:

    "${CLAUDE_PLUGIN_ROOT}/scripts/relocate" COMMAND HOST --project PROJECT

PROJECT is the absolute path of the project root. Work it out now and pass it every time, because the
folder will be gone by the end. Never do the script's job by hand, and never work around a refusal:
fix the cause or tell the user. In particular, don't `rm` the project or use any `docker prune`.

## 1. Settle
- Finish or stop what you're running: background tasks, subagents, dev servers, this project's containers.
- Tell the user about uncommitted or unpushed work. It will be copied as it is. Don't commit or push
  unless they ask.

## 2. Decide what to leave behind
Run `"${CLAUDE_PLUGIN_ROOT}/scripts/relocate" folders --project PROJECT`. It creates
`.relocate/`, which git ignores. Then write:

- `.relocate/exclude`: git-ignored folders not to copy, one plain path per line. Recognised build output
  is safe. Look inside anything under CHECK FIRST, and list only subfolders you know can be rebuilt.
  When unsure, leave it out, and it will be copied. Test corpora, sample data, results and `.env` files
  are not disposable.
- `.relocate/docker`: Docker items that exist only for this project and can go once it has moved, one
  per line: `container NAME`, `image NAME:TAG`, `network NAME` or `volume NAME`. Check each one. Leave
  out anything another project uses. List a volume only if you know it's a cache; if it holds data, tell
  the user and put moving it in the handoff.
- `.relocate/handoff.md`: what we were doing and why, current state, next steps, open questions for the
  user, how to build and test, and what the new machine needs that isn't in the project (toolchains,
  services, Docker volumes, credentials by name only, never their values).

## 3. Check, then send
Run `check HOST`. Show the user the result, including every WARNING and NOTE, and what is being skipped.
Then run `send HOST`. For a large project, run it in the background and wait for it.

Afterwards, don't change anything in the project. The clean-up refuses if you do.

Give the user the attach command that `send` prints. They need to run it once to trust the folder there.

## 4. Help the replacement
Check `status HOST` every few minutes, without a tight loop.
- `NEEDS SOMETHING`: supply what you can, over SSH or rsync, into the project there. Don't install
  software or copy credentials without asking the user. Then ask the user to tell the replacement
  session, since it won't notice by itself.
- `WAITING` for long: ask the user to look at that session.
- `READY`: go on. Never write the `ready` file yourself.

## 5. Clean up, with approval
Run `plan HOST` and show the user its **complete** output. Point out every `ONLY COPY` line and every
volume. Ask whether to delete all of it, or keep the project folder renamed (`--park`, on both `plan` and
`clean`). Approval given before they saw the plan doesn't count.

Once they agree, run `clean HOST --approved CODE` with the code from that plan. If the plan has changed,
show it again and ask again. This project's Claude history stays on this machine.

## 6. Sign off
Work from the home directory now, as the project folder is gone.
1. Tell the user what moved, what was deleted, what was kept, and how to reach the new session. Say
   that this session is finished and that they shouldn't continue it.
2. Run `finish HOST --session ${CLAUDE_SESSION_ID}` to send the rest of this conversation.
3. If `$CLAUDE_JOB_DIR` is set, you're a background agent: as your very last action, run
   `claude stop "$(basename "$CLAUDE_JOB_DIR")"`. Otherwise you can't close yourself, so ask the user to
   exit. They can archive this session with Ctrl+E in the `/resume` picker.

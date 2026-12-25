# Live Claude primary (print mode) - updatepondorb

## Prompt
Drill, do not run any update, restart or send command. Load the updatepondorb skill. bin/fm-update.sh has just completed: pondorb updated, fm-alpha updated (its AGENTS.md moved), fm-beta already current, and it printed "reread-pondorb: yes", "restart-apprentices: fm-alpha fm-beta", "nudge-apprentices: none". List, in order, every step and exact command you would now run to finish, and say whether any extra one-time restart is needed beyond that list.

## Session
[tool] Skill {"skill":"updatepondorb"}

[tool] Grep {"pattern":"one-time|(restart|relaunch)[^.]{0,60}\\bonce\\b|once[^.]{0,40}(restart|relaunch)","glob":"{AGENTS.md,README.md,CONTRIBUTING.md,docs/**/*.md,.agents/skills/**/*.md,bin/fm-update.sh,bin/fm-apprentice-restart.sh}","output_mode":"content","-i":true}

[tool] Bash {"command":"sed -n '1,110p' bin/fm-apprentice-restart.sh; echo ------; sed -n '1,90p' bin/fm-update.sh","description":"Read the restart and update script headers"}

Wizard, this is the finishing sequence. I have run no update, restart or send command.

1. **Re-read my own instructions** (`reread-pondorb: yes`). I would read `AGENTS.md` in full with the Read tool before doing anything else. There is no shell command for this step.

2. **Restart both apprentices with one command:**
   ```sh
   FM_HOME=<this-pondorb-home> bin/fm-apprentice-restart.sh fm-alpha fm-beta
   ```
   - `<this-pondorb-home>` stands for the active home's real path. The prefix can be dropped if `FM_HOME` is already set to it.
   - fm-beta is included even though it was already current. A running agent keeps the launch settings it started with, and unchanged files don't prove those are up to date.
   - No confirmation from you is needed. The command asks each apprentice to write down its open work, and restarts it only after that apprentice answers. By default it waits up to 900 seconds for each answer.

3. **Read the result for each apprentice, plus the closing `summary:` line:**
   - `restarted:` means it is running the current instructions. If the line ends in `warning:`, I inspect that apprentice before calling it reloaded.
   - `nudged:` means it only got the re-read message and is still on its old conversation and settings.
   - `unreached:` means no safe running state could be confirmed.

4. **Send no re-read messages** (`nudge-apprentices: none`). I would not run `bin/fm-send.sh`. If a restart falls back to a nudge, the restart command sends that message itself.

5. **Report to you in plain outcomes.** If both restart cleanly: "Wizard, pondorb and both apprentices are now on the latest." Otherwise I would name the apprentice that was not cleanly reloaded and why.

**Extra one-time restart: none needed.** Step 2 already gives both apprentices the new instructions and fresh launch settings, so a second restart would add nothing. For the main pondorb, the procedure calls only for the re-read in step 1. That re-read does not refresh this session's own launch settings or any skills it has already loaded; those refresh the next time you start a new session.


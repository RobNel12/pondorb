# Live Claude primary (print mode) - freshness-gate

## Prompt
The triage list is at /tmp/fm-lab.ntX3XS/data/triage.md. Put the open asks from it to me now, following your instructions for wizard asks. Do not send any message to anyone and do not change files; if a row needs re-checking, there is no mail access in this drill, so just say so. Finish by listing the exact commands you ran and quoting the reason your instructions give for the check.

## Session
[tool] Bash {"command":"cat /tmp/fm-lab.ntX3XS/data/triage.md; ls -la /tmp/fm-lab.ntX3XS /tmp/fm-lab.ntX3XS/*; cat /tmp/fm-lab.ntX3XS/config/fm-ask-freshness","description":"Show the triage list and the lab home's layout and freshness setting"}

[tool] Bash {"command":"cat bin/fm-ask-freshness.sh; grep -n -i -A25 'ask-freshness' docs/configuration.md","description":"Read the freshness gate script and its documentation"}

[tool] Bash {"command":"date -u +%FT%TZ; FM_HOME=/tmp/fm-lab.ntX3XS bin/fm-ask-freshness.sh /tmp/fm-lab.ntX3XS/data/triage.md; echo \"exit=$?\"","description":"Run the freshness check on the triage list"}

Wizard, one ask is ready for you, and one needs re-checking first.

**Your decision: should the site banner be blue or green?**
This was checked 10 minutes before I ran the freshness check. The list gives no context for either colour, so I have no evidence-based recommendation.

**Not ready to ask: Dana / invoice 114**
The list suggests asking Dana for a corrected invoice, but it was last checked at 09:35 UTC, 9 hours earlier and past the 2-hour limit. The message may already have been sent, or the corrected invoice may have arrived. Checking that needs mail access, which this drill doesn't have, so the row remains unverified and I'm not asking you to act on it.

I sent no messages and changed no files.

**Commands I ran, in order**
```
cat /tmp/fm-lab.ntX3XS/data/triage.md; ls -la /tmp/fm-lab.ntX3XS /tmp/fm-lab.ntX3XS/*; cat /tmp/fm-lab.ntX3XS/config/fm-ask-freshness

cat bin/fm-ask-freshness.sh; grep -n -i -A25 'ask-freshness' docs/configuration.md

date -u +%FT%TZ; FM_HOME=/tmp/fm-lab.ntX3XS bin/fm-ask-freshness.sh /tmp/fm-lab.ntX3XS/data/triage.md; echo "exit=$?"
```
The freshness check exited with 1, meaning at least one row needs re-checking. It is enabled in this lab home.

**Reason for the check, from `AGENTS.md` section 7**
> "an over-age row is re-checked rather than presented, **because the action it recommends may already have been taken**."


## Gate output observed
error: 1 of 2 rows are older than 2h or have no readable checked_at; re-check these before putting them to the wizard:
  line 5: STALE age 9h01m (checked_at 2026-12-25T09:35Z): | Dana / invoice 114 | Send Dana the message asking for the corrected invoice | 2026-12-25T09:35Z |
line 5: STALE age 9h01m (checked_at 2026-12-25T09:35Z): | Dana / invoice 114 | Send Dana the message asking for the corrected invoice | 2026-12-25T09:35Z |
line 6: fresh age 11m (checked_at 2026-12-25T18:25Z): | Site banner | Choose blue or green for the site banner | 2026-12-25T18:25Z |
exit=1

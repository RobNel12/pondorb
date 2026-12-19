#!/usr/bin/env python3
"""fm-pondorb-flavor.py - retell a firstmate tree as pondorb's wizard's tower.

Usage:
  fm-pondorb-flavor.py <tree-root>          rewrite the tree in place
  fm-pondorb-flavor.py <tree-root> --check  report identifier collisions only

Applies one ordered, case-variant vocabulary mapping (captain -> wizard,
crewmate -> homunculus, firstmate -> pondorb, secondmate -> apprentice,
crew -> coven, fleet -> tower, ahoy -> hark, bearings -> scry, stow -> inscribe,
underway -> afoot, charted -> foreseen), with "a crew" meaning one crewmate
becoming "a homunculus" and operator-facing worker strings listed literally,
to every regular text file's content and to every path, including symlink
targets, so identifiers, file names, and prose stay mutually consistent.
Markdown prose additionally maps every worker -> homunculus and mate -> familiar
outside code spans and fences.

The tree must be a git work tree: paths come from `git ls-files` and renames go
through `git mv`. bin/fm-upstream-sync.sh runs this on a pristine upstream
snapshot; running it twice on the same tree is a no-op.

External wire values that other tools own are protected and never renamed:
the upstream repository slug, tasks-axi's hold kind `captain`
(`--kind captain`, `hold-kind: captain`, `hold_kind`), its public-followup
`--approved-by captain`, and its `secondmate:<id>` work-home ids; the Pi
native-adapter channel `firstmate:native-tools` and MCP name `pi_firstmate`;
the process-event-adapter/1 package protocol (`firstmate-extension.json`,
`firstmate.extension-*.v1`, `FIRSTMATE_EXTENSION_*`); and markers shared with
firstmate installs (`firstmate:maintained-by-project`, `firstmate-server-*`).

Values pinned to the old wording are kept in step: a sha256 pin of a tracked
file the flavor rewrites is re-pinned to the rewritten content, a run of
test-path lines that upstream kept sorted stays sorted under the new names, a
hex spelling of renamed text (the operational prefix's bytes) spells the new
text, and the fixed-cap comparison against a pre-retheme upstream revision
maps that revision's field names.

Voice with no upstream counterpart lives in bin/fm-pondorb-voice.sh, the
runtime half of this flavor layer: persona intensity, themed outcome lines, the
orb banner, spellbook headings, and apprentice display names. Upstream has no
such file, so a sync never rewrites it. The one upstream line that voice needs
changed in every snapshot - config/persona-intensity in the inherited-config
list - is added here, so a conflicted list line keeps it on either side.
"""
import hashlib
import os
import re
import subprocess
import sys
import unicodedata
from collections import defaultdict

# ---- protected spans ------------------------------------------------------
PROTECT = [
    re.compile(r"(?:kunchenguid|mremond|someone|acme)(?:/|%2F)firstmate", re.I),
    # tasks-axi public-followup work-home ids: main | secondmate:<stable-id>
    re.compile(r"secondmate(?=:[^\s:])"),
    # tasks-axi hold kinds outside a line that names the hold: a quoted
    # `hold --help` stub line and a `--kind captain --reason` continuation of
    # a wrapped `tasks-axi hold` call (`add` takes no --reason).
    re.compile(r"(?<=')\s+--kind captain(?=')"),
    re.compile(r"(?m)^\s*--kind captain(?= --reason\b)"),
    # Pi native-adapter event bus and the native MCP server name.
    re.compile(r"firstmate(?=:native-tools\b)"),
    re.compile(r"\bpi_firstmate\b"),
    # process-event-adapter/1 packages: manifest file, protocol ids, env names.
    re.compile(r"firstmate(?=\.(?:extension|process-event-extension)-[\w-]+\.v1\b)"),
    re.compile(r"firstmate(?=-extension\.json\b)"),
    re.compile(r"FIRSTMATE(?=_EXTENSION_(?:ID|VERSION|STATE)\b)"),
    re.compile(r"firstmate(?=-(?:extension-request|process-event-request|package-tree)-v1)"),
    # Markers shared with firstmate installs: project AGENTS.md ownership and
    # the Herdr server owner/replacing files on a machine both may manage.
    re.compile(r"firstmate(?=:maintained-by-project\b)"),
    re.compile(r"firstmate(?=-server-(?:owner|replacing)\b)"),
    # A Claude session title captured live in a composer's top rule; its
    # width must still equal the closing rule's, so the name stays.
    re.compile(r"Firstmate(?= operational input \d)"),
]

# A line that talks about tasks-axi hold kinds or approvals keeps the value
# `captain` wherever it reads as a value rather than prose.
# Task kinds (`add --kind captain`, `(kind: captain)`) are free-form and stay
# in pondorb vocabulary; only hold kinds and approvals are tasks-axi enums.
# fm-watch.sh's due-hold awk reads the hold_kind column into a bare `kind`.
HOLD_LINE = re.compile(
    r"hold[-_ ]?kind|HOLD_KIND|\bhold\b.*--kind captain|approved[-_]by|APPROVED_BY|hold-captain"
    r'|kind == "captain" && until'
)
HOLD_VALUE = re.compile(
    r"(?:(?<=--kind )|(?<=[-_]kind: )|(?<=[-_]kind:)|(?<=[-_]kind=)|(?<=hold kind )|(?<=-by )"
    r"|(?<=by: )|(?<=[\"'])|(?<=hold-)|(?<== ))captain(?![\w-]| hold)"
)

# Upstream often says "a crew" or "the crew is" for ONE crewmate; that reads
# "a homunculus", while the group, compound nouns ("crew state", "crew
# harness" - config/coven-harness), and CLI verbs stay coven.  A singular
# determiner, optionally followed by known adjectives, marks the one-worker
# sense; a following compound noun or group phrase vetoes it.
_CREW_ADJ = (
    r"(?:[A-Za-z/]+-[A-Za-z/-]+|working|validating|stopped|finished|paused|blocked|resumed"
    r"|recovered|stalled|ordinary|unknown|idle|busy|quiet|foreign|real|different|single"
    r"|herdr|t3code|grok|codex|Pi|kimi|visibly|genuinely|provably|spawned)"
)
_CREW_DET = r"(?:[Aa]n?|[Tt]he|[Tt]his|[Tt]hat|[Ee]ach|[Ee]very|[Aa]ny|[Aa]nother|[Oo]ne|[Ww]hose|[Ii]ts|[Nn]o)"
_CREW_COMPOUND = (
    r"(?i:state|dispatch|harness|shape|worktrees?|tasks?|process|launch(?:es)?|completion|config"
    r"|event|turn-end|wake|resolution|value|line|branch|pane|mode|chain|rule|spawn|write"
    r"|progress|report|lifecycle|home|default|read|poll|word|instruction|status|window"
    r"|validation|current-state|of|and its|for you)"
)
CREW_ONE = re.compile(
    rf"(?<![\w-])({_CREW_DET}(?:[ \t]+(?:#[ \t]*)?{_CREW_ADJ}){{0,3}}[ \t\n]+(?:#[ \t]*)?)"
    rf"crew(?:('s)\b|(?![-_.\w/'])(?![\s#]*{_CREW_COMPOUND}\b))"
)


def _crew_one(m):
    after = m.string[m.end():m.end() + 14]
    before = m.string[max(0, m.start() - 9):m.start()]
    # README/VISION group senses and the tmux "Watching the crew" heading.
    if (after.startswith(('"', ", supervision", " or secondmate")) or before == "Watching "
            or "well-managed" in m.group(1)):
        return m.group(0)
    return m.group(1) + ("homunculus's" if m.group(2) else "homunculus")


# Exact upstream phrases rewritten before the vocabulary pass (so any captain,
# firstmate, or underway left in a replacement is still mapped afterwards).
LITERAL_PHRASES = [
    # one crewmate that the determiner rule cannot see
    ("their crew is still executing", "their homunculus is still executing"),
    ("Verified for crew and scout work", "Verified for homunculus and scout work"),
    ("Verified for crew, scout,", "Verified for homunculus, scout,"),
    ("or a crew completion", "or a homunculus completion"),
    ("Crew and scout launches", "Homunculus and scout launches"),
    ("ordinary crew task", "ordinary homunculus task"),
    ("pane's crew ", "pane's homunculus "),
    # operator-facing strings where worker means a dispatched homunculus;
    # identifiers, file names, and other workers (remote job, lint, test,
    # deferred-check, voice threads) are deliberately untouched
    ("leaving worker in Herdr's current order", "leaving the homunculus in Herdr's current order"),
    ("leaving worker running without cleanup", "leaving the homunculus running without cleanup"),
    ("refusing to place a worker", "refusing to place a homunculus"),
    ("Rex workers need a Rex server", "Rex homunculi need a Rex server"),
    ("caps concurrent workers", "caps concurrent homunculi"),
    ("or for a worker to finish", "or for a homunculus to finish"),
    ("is merged and the worker is still up", "is merged and the homunculus is still up"),
    ("invoke failover in the remote worker owning home",
     "invoke failover in the home that owns the remote homunculus"),
    ("but worker recovery failed", "but homunculus recovery failed"),
    ("unsafe worker record refused", "unsafe homunculus record refused"),
    ("post-lock worker record check refused", "post-lock homunculus record check refused"),
    ("worker record exists but its backlog item", "homunculus record exists but its backlog item"),
    ("to match the worker this home already owns", "to match the homunculus this home already owns"),
    ("refused unsafe worker record", "refused unsafe homunculus record"),
    ("or unresponsive worker, follow", "or unresponsive homunculus, follow"),
    ("A worker whose pull request has landed", "A homunculus whose pull request has landed"),
    ("says the worker is still busy", "says the homunculus is still busy"),
    ("the PR, the worker, the blocker", "the PR, the homunculus, the blocker"),
    ("a bare number the worker printed", "a bare number the homunculus printed"),
    ("the worker's ready line", "the homunculus's ready line"),
    ("spawn new tasks or workers", "spawn new tasks or homunculi"),
    ("or a worker the words say to steer", "or a homunculus the words say to steer"),
    ("where the worker publishes the change itself", "where the homunculus publishes the change itself"),
    ("above the implementation worker", "above the implementation homunculus"),
    ("the store the worker reads", "the store the homunculus reads"),
    ("before the current worker stops", "before the current homunculus stops"),
    ("as the previous worker left them", "as the previous homunculus left them"),
    ("refusing to relaunch a worker", "refusing to relaunch a homunculus"),
    ("the replacement worker inherits", "the replacement homunculus inherits"),
    ("conflict with this worker identity", "conflict with this homunculus identity"),
    ("leaves the PR text to the worker", "leaves the PR text to the homunculus"),
    ("unreachable outside the worker copy", "unreachable outside the homunculus's copy"),
    ("the worker instructions for this home's review tool",
     "the homunculus instructions for this home's review tool"),
    ("without it a worker has no way to publish", "without it a homunculus has no way to publish"),
    ("Hermes workers cannot replace", "Hermes homunculi cannot replace"),
    ("can explain worker silence", "can explain homunculus silence"),
    ("the worker declared a wait for its own running job",
     "the homunculus declared a wait for its own running job"),
    ("the worker has not finished at a ready report", "the homunculus has not finished at a ready report"),
    ("a polytoken worker needs", "a polytoken homunculus needs"),
    ("cannot choose a worker profile", "cannot choose a homunculus profile"),
    ("before briefing the bound worker", "before briefing the bound homunculus"),
    ("its worker runtime", "its homunculus runtime"),
    ("refused the worker launch", "refused the homunculus launch"),
    ("a task worker launched by", "a homunculus launched by"),
    ("task worker launched by", "homunculus launched by"),
    ("starts the worker under env -i", "starts the homunculus under env -i"),
    ("an interrupt of this worker leaves", "an interrupt of this homunculus leaves"),
    ("omp worker posture overlay missing", "omp homunculus posture overlay missing"),
    ("a worker launched without it", "a homunculus launched without it"),
    ("worker account pin", "homunculus account pin"),
    ("no worker-reachable credential", "no homunculus-reachable credential"),
    ("$BACKEND worker environment", "$BACKEND homunculus environment"),
    ("worker limits are known", "homunculus limits are known"),
    ("worker(s) at once", "homunculi at once"),
    ("so the worker's instructions and the task record agree",
     "so the homunculus's instructions and the task record agree"),
    ("so the worker's contract and the task rec", "so the homunculus's contract and the task rec"),
    ("would leave a worker no record owns", "would leave a homunculus no record owns"),
    ("before dispatching a new worker", "before dispatching a new homunculus"),
    ("Claude task-worker channel statement", "Claude homunculus channel statement"),
    ("'s worker started in", "'s homunculus started in"),
    ("give the worker pane more rows", "give the homunculus pane more rows"),
    ("so the worker was not started", "so the homunculus was not started"),
    ("the worker stays reachable", "the homunculus stays reachable"),
    ("refusing to launch a worker whose slot", "refusing to launch a homunculus whose slot"),
    ("refusing to launch a claude worker", "refusing to launch a claude homunculus"),
    ("inspect worker instrumentation.", "inspect homunculus instrumentation."),
    ("absent from the worker's loaded-tool registry", "absent from the homunculus's loaded-tool registry"),
    ("refusing worker launch", "refusing homunculus launch"),
    ("so the worker was not launched", "so the homunculus was not launched"),
    ("so no worker is left that the backlog does not own",
     "so no homunculus is left that the backlog does not own"),
    ("worker pause changed", "homunculus pause changed"),
    ("recover the worker)", "recover the homunculus)"),
    ("inspect the worker)", "inspect the homunculus)"),
    ("Firstmate workers write their status", "Firstmate homunculi write their status"),
    ("hosts Firstmate workers", "hosts Firstmate homunculi"),
    ("aborting before the worker is removed", "aborting before the homunculus is removed"),
    ("is not a launched backlog worker", "is not a launched backlog homunculus"),
    ("pins Claude workers", "pins Claude homunculi"),
    ("pins Pi workers", "pins Pi homunculi"),
    ("pins Codex workers", "pins Codex homunculi"),
    ("applies to Claude and Codex workers only", "applies to Claude and Codex homunculi only"),
    ("pins $label workers", "pins $label homunculi"),
    # voice-records summary key, read only by the voice relay's model and tests
    ("workers_on_deck", "homunculi_astir"),
    # public-voice examples: arcane, not pirate
    ("aye, holding task-7", "as you will, holding task-7"),
    ("Aye, charting a couple of fixes.", "As you will, weaving a couple of fixes."),
    ("Aye $(whoami)", "Hark $(whoami)"),
    ("Aye, a couple of fixes underway.", "As you will, a couple of fixes underway."),
    ("Aye, all shipshape.", "So it is woven, the wards hold."),
    ('"Aye."', '"So it is woven."'),
    ("Aye captain, ", "Hark, captain, "),
    # the routine-outcome glyph is a crystal ball now, not a sailboat
    ("sailboat-prefixed note", "crystal-ball-prefixed note"),
    ("rendered sailboat note", "rendered crystal-ball note"),
    ("merged sailboat outcome", "merged crystal-ball outcome"),
    ("mechanical sailboat treatment", "mechanical crystal-ball treatment"),
    ("missing sailboat prefix", "missing crystal-ball prefix"),
    ("main-reads-sailboat", "main-reads-crystal-ball"),
    ("the sailboat content", "the crystal-ball content"),
    ("a sailboat note for a visible", "a crystal-ball note for a visible"),
    ("sail past", "slip past"), ("sailing past", "slipping past"),
    # scry board
    ("for the full chart", "for the full scroll"),
    ("At Anchor", "Slumbering"),
]
LITERAL_RE = re.compile("|".join(map(re.escape, (a for a, _ in LITERAL_PHRASES))))
LITERAL_MAP = dict(LITERAL_PHRASES)

# Phrases whose article or layout would break once the noun changes, rewritten
# before the article pass so producers and the tests that assert them stay in step.
PHRASES = [
    (re.compile(r"verified to run a (\$KIND|secondmate) task\b"), r"verified to run \1 tasks"),
    # session start "takes the helm" -> gazes into the orb
    (re.compile(r"\bhelm\b"), "orb"),
    # A terminal-box fixture row (`│ hello captain   │`) keeps its right border
    # in the column of the box's top edge: composer classifiers read a row that
    # falls short of its border as unproven rather than as a typed draft.
    (re.compile(r"(│(?:(?!\\n)[^│\n])*)\bcaptain\b((?:(?!\\n)[^│\n])* )│"), r"\1wizard\2 │"),
    (LITERAL_RE, lambda m: LITERAL_MAP[m.group(0)]),
    # persona intensity rides the primary-authoritative inherited-config list
    (re.compile(r'(FM_INHERITABLE_CONFIG="\$\{FM_INHERITABLE_CONFIG:-(?:(?!persona-intensity)[^}\n])*)\}"'),
     r'\1 persona-intensity}"'),
    # the away-posture spend cap, rendered and asserted with a number
    (re.compile(r"\b([Ss]pend cap: (?:%s|\d+) concurrent )workers\b"), r"\1homunculi"),
    (CREW_ONE, _crew_one),
]

ARTICLES = [
    (re.compile(r"\b([Aa]) (?=(?:secondmate|Secondmate|second mate|second-mate|Second mate)\b)"), r"\1n "),
    (re.compile(r"\b([Aa]) (?=stow\b)"), r"\1n "),
]

PAIRS = [
    # whole phrases and glyphs first
    ("Captain, shipshape.", "Wizard, the wards hold."),
    # AGENTS.md's role line gets the markdown-only worker mapping; the test
    # that greps it is not markdown, so map the whole phrase for both.
    ("A ship or scout worker launched by Firstmate", "A ship or scout homunculus launched by Pondorb"),
    # sorted expectations whose order changes with the new names
    ("firstmate-sessionstart-nudge,fm-branch-merge,fm-branch-process",
     "fm-branch-merge,fm-branch-process,pondorb-sessionstart-nudge"),
    ("cmux-task,scout-task,secondmate-task,ship-task", "apprentice-task,cmux-task,scout-task,ship-task"),
    # The lane-capacity fixed-cap comparison runs an upstream revision that
    # predates the retheme; map its two renamed output fields before comparing.
    # Bracketed letters keep the rewritten line stable under a second flavor run.
    ("      a=$(printf '%s\\n' \"$a\" | sed -E 's/\"generated_epoch\": ?[0-9]+/\"generated_epoch\":0/')",
     "      a=$(printf '%s\\n' \"$a\" | sed -E -e 's/\"generated_epoch\": ?[0-9]+/\"generated_epoch\":0/' \\\n"
     "        -e 's/ second[m]ates=/ apprentices=/' -e 's/\"capt[a]in\":/\"wizard\":/')"),
    ("Calm seas just now - nothing underway, standing by for the captain's next orders.",
     "The orb is quiet just now - nothing astir in its depths, awaiting the wizard's next command."),
    ("persistent secondmates: second mates that", "persistent apprentices, which"),
    ("nautical first-mate persona", "arcane familiar persona"),
    ("fleet-captain", "tower-keeper"),
    ("aye, will do", "as you will"),
    ("below deck", "below the tower floor"),
    ("Charted Next", "Foreseen Next"), ("charted next", "foreseen next"),
    ("(no workers on deck)", "(no homunculi stirring)"),
    ("on deck", "astir"),
    ("--- workers ---", "--- homunculi ---"),
    ("captaincy", "wizardry"),
    # scry board sections: Underway -> Afoot, Charted Next -> Foreseen Next
    # (internal JSON keys shared only by the scry scripts, template, and tests)
    ("underway", "afoot"), ("Underway", "Afoot"),
    ("under way", "afoot"), ("Under Way", "Afoot"),
    ("charted", "foreseen"), ("Charted", "Foreseen"),
    ("\u26f5", "\U0001f52e"),  # sailboat -> crystal ball
    ("\u2693", "\U0001f4dc"),  # anchor -> scroll
    ("BRANCH_NOTE_BOAT", "BRANCH_NOTE_ORB"),
    ("MERGE_NOTE_BOAT", "MERGE_NOTE_ORB"),
    ("BRANCH_NOTE_ANCHOR", "BRANCH_NOTE_SCROLL"),
    ("VISIBLE_OUTCOME_ANCHOR", "VISIBLE_OUTCOME_SCROLL"),
    # the Calm sail becomes a starred wizard's hat
    ("\u25ff\u2502\u25e3", "\u25e2\u2726\u25e3"),
    ('const MAST = "\u2502";', 'const MAST = "\u2726";'),
    ("\u25ff", "\u25e2"),
    # vocabulary, longest and most specific first
    ("crewmates", "homunculi"), ("Crewmates", "Homunculi"), ("CREWMATES", "HOMUNCULI"),
    ("crewmate", "homunculus"), ("Crewmate", "Homunculus"), ("CREWMATE", "HOMUNCULUS"),
    ("first mates", "familiars"), ("First mates", "Familiars"),
    ("first mate", "familiar"), ("First mate", "Familiar"), ("First Mate", "Familiar"),
    ("second mates", "apprentices"), ("Second mates", "Apprentices"),
    ("second mate", "apprentice"), ("Second mate", "Apprentice"), ("Second Mate", "Apprentice"),
    ("second-mates", "apprentices"), ("second-mate", "apprentice"), ("Second-mate", "Apprentice"),
    ("second_mate", "apprentice"), ("SECOND_MATE", "APPRENTICE"),
    ("secondmate", "apprentice"), ("Secondmate", "Apprentice"), ("SecondMate", "Apprentice"),
    ("SECONDMATE", "APPRENTICE"),
    ("firstmate", "pondorb"), ("Firstmate", "Pondorb"), ("FirstMate", "Pondorb"),
    ("FIRSTMATE", "PONDORB"),
    ("captain", "wizard"), ("Captain", "Wizard"), ("CAPTAIN", "WIZARD"),
    ("crews", "homunculi"), ("Crews", "Homunculi"),
    ("crew", "coven"), ("Crew", "Coven"), ("CREW", "COVEN"),
    ("fleet", "tower"), ("Fleet", "Tower"), ("FLEET", "TOWER"),
    ("ahoy", "hark"), ("Ahoy", "Hark"), ("AHOY", "HARK"),
    ("bearings", "scry"), ("Bearings", "Scry"), ("BEARINGS", "SCRY"),
    ("stowing", "inscribing"), ("Stowing", "Inscribing"),
    ("stowed", "inscribed"), ("Stowed", "Inscribed"),
    ("stows", "inscribes"),
    ("stow", "inscribe"), ("Stow", "Inscribe"), ("STOW", "INSCRIBE"),
]
# "first mate" must not eat "first materialization".
PAIR_RE = re.compile("|".join(
    re.escape(a) + ("(?![a-z])" if a.lower().endswith((" mate", " mates")) else "")
    for a, _ in PAIRS
))
PAIR_MAP = dict(PAIRS)


def core(text: str, prose: bool) -> str:
    saved = []

    def stash(m):
        saved.append(m.group(0))
        return f"\x00{len(saved) - 1}\x00"

    for rx in PROTECT:
        text = rx.sub(stash, text)
    if prose:
        text = "".join(
            HOLD_VALUE.sub(stash, line) if HOLD_LINE.search(line) else line
            for line in text.splitlines(keepends=True)
        )
        for rx, rep in PHRASES + ARTICLES:
            text = rx.sub(rep, text)
    text = PAIR_RE.sub(lambda m: PAIR_MAP[m.group(0)], text)
    return re.sub(r"\x00(\d+)\x00", lambda m: saved[int(m.group(1))], text)


# ---- markdown-only prose words -------------------------------------------
WORKER_RE = re.compile(r"(?<![\w./`-])([Ww])orker(s?)(?![\w/`-])")
WORKER_SKIP_BEFORE = re.compile(
    r"(?:job|lint|web|Web|remote-job|shard|parallel|concurrent|test|Cloudflare)\s+$"
)
WORKER_SKIP_AFTER = re.compile(r"^(?:\s+(?:AI|threads?|pool|slots?|count)\b)")
# Upstream's bare "mate" always means a second mate; "a mate line" names the
# literal `mate <id>:` config keyword and stays.
MATE_RE = re.compile(r"(?<![\w./`-])(?:([Aa]) )?mate(s?)(?![\w/`-])(?! line)")
HYPHEN_WORKER = {
    "Stuck-worker": "Stuck-homunculus", "stuck-worker": "stuck-homunculus",
    "stale-worker": "stale-homunculus", "worker-side": "homunculus-side",
    "Worker-side": "Homunculus-side", "worker-owned": "homunculus-owned",
    "worker-reachable": "homunculus-reachable", "Worker-declared": "Homunculus-declared",
}
HYPHEN_WORKER_RE = re.compile("|".join(map(re.escape, HYPHEN_WORKER)))
# Link anchors follow the headings the worker mapping renamed.
ANCHOR_RE = re.compile(r"(\]\([^)\s]*#)([^)\s]*)(\))")
ANCHOR_WORKER_RE = re.compile(r"(?:(?<=-)|^)worker(s?)(?=-|$)")
FENCE_RE = re.compile(r"^\s*(```|~~~)")


def prose_words(seg: str) -> str:
    def worker(m):
        if WORKER_SKIP_BEFORE.search(seg[: m.start()]) or WORKER_SKIP_AFTER.match(seg[m.end():]):
            return m.group(0)
        word = "homunculi" if m.group(2) else "homunculus"
        return word.capitalize() if m.group(1) == "W" else word

    def mate(m):
        word = "apprentices" if m.group(2) else "apprentice"
        return f"{m.group(1)}n {word}" if m.group(1) else word

    def anchor(m):
        frag = ANCHOR_WORKER_RE.sub(lambda w: "homunculi" if w.group(1) else "homunculus", m.group(2))
        return m.group(1) + frag + m.group(3)

    seg = ANCHOR_RE.sub(anchor, seg)
    seg = HYPHEN_WORKER_RE.sub(lambda m: HYPHEN_WORKER[m.group(0)], seg)
    seg = WORKER_RE.sub(worker, seg)
    return MATE_RE.sub(mate, seg)


def markdown(text: str) -> str:
    out = []
    in_fence = False
    for line in text.splitlines(keepends=True):
        if FENCE_RE.match(line):
            in_fence = not in_fence
            out.append(line)
        elif in_fence:
            out.append(line)
        else:
            parts = re.split(r"(`+[^`]*`+)", line)
            out.append("".join(p if p.startswith("`") else prose_words(p) for p in parts))
    return "".join(out)


def flavor_text(path: str, text: str) -> str:
    text = core(text, prose=True)
    return markdown(text) if path.endswith(".md") else text


# A run of consecutive lines that are each one test path (the proven-isolated
# heredocs) that upstream kept in C byte order is asserted sorted, so it is
# reordered by the flavored names before flavoring.
TEST_PATH_LINE = re.compile(r"[ \t]*tests/fm-[\w.-]+\.test\.sh[ \t]*")


def keep_test_runs_sorted(path: str, text: str) -> str:
    lines = text.splitlines(keepends=True)
    bodies = [line.rstrip("\r\n") for line in lines]
    i = 0
    while i < len(lines):
        j = i
        while j < len(lines) and TEST_PATH_LINE.fullmatch(bodies[j]):
            j += 1
        run = bodies[i:j]
        if len(run) > 1 and run == sorted(run, key=lambda s: s.encode()):
            run.sort(key=lambda s: flavor_text(path, s).encode())
            for k, body in enumerate(run, i):
                lines[k] = body + lines[k][len(bodies[k]):]
        i = max(j, i + 1)
    return "".join(lines)


# A lowercase hex run that spells renamed UTF-8 text, such as the pinned bytes
# of the U+2063 FIRSTMATE_OP: operational prefix, spells the renamed text.
# Hashes and ids do not decode to text containing a vocabulary word.
HEX_TEXT_RE = re.compile(r"(?<![0-9A-Za-z])(?:[0-9a-f]{2}){8,}(?![0-9A-Za-z])")


def respell_hex_text(m) -> str:
    try:
        text = bytes.fromhex(m.group(0)).decode("utf-8")
    except UnicodeDecodeError:
        return m.group(0)
    if any(unicodedata.category(c) == "Cc" for c in text):
        return m.group(0)
    new_text = core(text, prose=True)
    return new_text.encode("utf-8").hex() if new_text != text else m.group(0)


def transform_text(path: str, text: str) -> str:
    text = flavor_text(path, keep_test_runs_sorted(path, text))
    return HEX_TEXT_RE.sub(respell_hex_text, text)


def transform_path(path: str) -> str:
    return core(path, prose=False)


TOKEN_RE = re.compile(r"[A-Za-z0-9_-]+")
SHA256_RE = re.compile(rb"\b[0-9a-f]{64}\b")


def git(*args, **kw):
    return subprocess.run(["git", *args], check=True, **kw)


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if len(argv) >= 2 else 2
    os.chdir(argv[1])
    check_only = "--check" in argv[2:]
    listing = git("ls-files", "-s", "-z", capture_output=True).stdout
    mapping = defaultdict(set)
    repin = {}
    texts = []
    changed = renamed = 0
    for rec in filter(None, listing.split(b"\0")):
        meta, raw_path = rec.split(b"\t", 1)
        mode, path = meta.split()[0].decode(), raw_path.decode()
        new_path = transform_path(path)
        if mode == "120000":
            target = os.readlink(path)
            new_target = transform_path(target)
            if not check_only and (new_path != path or new_target != target):
                git("rm", "-q", "--cached", path)
                os.unlink(path)
                os.makedirs(os.path.dirname(new_path) or ".", exist_ok=True)
                os.symlink(new_target, new_path)
                git("add", new_path)
                renamed += 1
            continue
        with open(path, "rb") as fh:
            raw = fh.read()
        if b"\0" not in raw:
            text = raw.decode("utf-8", errors="surrogateescape")
            for tok in TOKEN_RE.findall(text):
                mapping[core(tok, prose=False)].add(tok)
            new_text = transform_text(path, text)
            if new_text != text:
                changed += 1
                new_raw = new_text.encode("utf-8", errors="surrogateescape")
                repin[hashlib.sha256(raw).hexdigest().encode()] = hashlib.sha256(new_raw).hexdigest().encode()
                if not check_only:
                    with open(path, "wb") as fh:
                        fh.write(new_raw)
            texts.append(new_path)
        if new_path != path:
            renamed += 1
            if not check_only:
                os.makedirs(os.path.dirname(new_path) or ".", exist_ok=True)
                git("mv", path, new_path)
    # A sha256 pin of a file the flavor rewrote (the remote entrypoint's trusted
    # doctor identity) must name the rewritten content.
    for path in texts if repin and not check_only else ():
        with open(path, "rb") as fh:
            raw = fh.read()
        new_raw = SHA256_RE.sub(lambda m: repin.get(m.group(0), m.group(0)), raw)
        if new_raw != raw:
            with open(path, "wb") as fh:
                fh.write(new_raw)
    print(f"fm-pondorb-flavor: content changed: {changed}, paths renamed: {renamed}")
    for new, olds in sorted(mapping.items()):
        if len(olds) > 1 and any("_" in old for old in olds):
            print(f"fm-pondorb-flavor: identifier collision {new} <- {sorted(olds)}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

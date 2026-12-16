#!/usr/bin/env python3
"""fm-pondorb-flavor.py - retell a firstmate tree as pondorb's wizard's tower.

Usage:
  fm-pondorb-flavor.py <tree-root>          rewrite the tree in place
  fm-pondorb-flavor.py <tree-root> --check  report identifier collisions only

Applies one ordered, case-variant vocabulary mapping (captain -> wizard,
crewmate -> homunculus, firstmate -> pondorb, secondmate -> apprentice,
crew -> coven, fleet -> tower, ahoy -> hark, bearings -> scry, stow -> inscribe)
to every regular text file's content and to every path, including symlink
targets, so identifiers, file names, and prose stay mutually consistent.
Markdown prose additionally maps worker -> homunculus and mate -> familiar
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
     "The pond is still just now - nothing astir, awaiting the wizard's next command."),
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

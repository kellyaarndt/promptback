#!/usr/bin/env python3
"""Install or remove the PromptBack hook in Claude Code's user settings.

  python3 scripts/install-hook.py            install (or update)
  python3 scripts/install-hook.py --dry-run  show what would change, write nothing
  python3 scripts/install-hook.py --remove   uninstall

It copies the hook script to ~/Library/Application Support/PromptBack/ and adds one
entry per event to ~/.claude/settings.json. Your other hooks and settings are kept,
and a timestamped backup of settings.json is written first.
"""
import json
import shutil
import sys
import time
from pathlib import Path

EVENTS = {
    # event: extra handler fields
    "SessionStart": {"async": True},
    "UserPromptSubmit": {"async": True},
    "Stop": {"async": True},
    "Notification": {"async": True},
    "SessionEnd": {"timeout": 3},
}
MARKER = "promptback-hook.sh"

repo = Path(__file__).resolve().parent.parent
src = repo / "hooks" / "claude-code" / MARKER
support = Path.home() / "Library" / "Application Support" / "PromptBack"
dest = support / MARKER
settings_path = Path.home() / ".claude" / "settings.json"

dry = "--dry-run" in sys.argv
remove = "--remove" in sys.argv

settings = {}
if settings_path.exists():
    settings = json.loads(settings_path.read_text() or "{}")
before = json.dumps(settings, indent=2, sort_keys=True)
hooks = settings.setdefault("hooks", {})

# Drop any earlier PromptBack entries, leave everything else alone.
for event in list(hooks.keys()):
    groups = []
    for group in hooks[event]:
        kept = [h for h in group.get("hooks", []) if MARKER not in h.get("command", "")]
        if kept:
            groups.append({**group, "hooks": kept})
    if groups:
        hooks[event] = groups
    else:
        del hooks[event]

if not remove:
    command = f'"{dest}"'
    for event, extra in EVENTS.items():
        hooks.setdefault(event, []).append({"hooks": [{"type": "command", "command": command, **extra}]})
if not hooks:
    del settings["hooks"]

after = json.dumps(settings, indent=2, sort_keys=True)
if before == after:
    print("No change to", settings_path)
    sys.exit(0)

if dry:
    import difflib
    print("".join(difflib.unified_diff(before.splitlines(True), after.splitlines(True),
                                       "settings.json (now)", "settings.json (after)")))
    print("\nDry run: nothing written.")
    sys.exit(0)

if settings_path.exists():
    backup = settings_path.with_name(f"settings.json.promptback-backup-{time.strftime('%Y%m%d-%H%M%S')}")
    shutil.copy2(settings_path, backup)
    print("Backup:", backup)
if not remove:
    support.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dest)
    dest.chmod(0o755)
    print("Hook script:", dest)
settings_path.parent.mkdir(parents=True, exist_ok=True)
settings_path.write_text(json.dumps(settings, indent=2) + "\n")
print(("Removed PromptBack hooks from " if remove else "Installed PromptBack hooks in ") + str(settings_path))
print("New Claude Code sessions pick this up. Restart running sessions to include them.")

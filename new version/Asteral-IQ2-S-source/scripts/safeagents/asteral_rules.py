"""Asteral's SafeAgents rule pack (atif-scan plugin).

Loaded by Asteral Code with:
    safeagents http://127.0.0.1:7777 127.0.0.1:<port> --plugin <this file>:checks --block-severity high

SafeAgents runs these checks on every tool call the model emits, before Asteral Code sees it. Findings at or above
--block-severity (HIGH by default) replace the call with a "[safeagents] blocked call" notice, so nothing runs.

Severity policy (a pre-execution filter, not a sandbox — the macOS sandbox and Asteral's checkpoints still apply):
  CRITICAL  credentials, exfiltration, disabling protections, persistence outside the project  -> blocked
  HIGH      destructive or writing commands/tools aimed outside the project, publishing, pushing -> blocked
  MEDIUM    ordinary deletions and overwrites inside the project                               -> flagged (journal only;
            the harness checkpoints the project and pauses on mass deletions instead)

Environment (set by Asteral Code):
  ASTERAL_SA_ROOTS   the project folder(s), os.pathsep-separated
  ASTERAL_SA_HOME    the user's real home folder
"""
from __future__ import annotations

import os
import posixpath
import re
import shlex

from atif_scan import Channel, CheckSpec, RegexDetector, Severity, SurfaceDetector

ROOTS = [r.rstrip("/") for r in os.environ.get("ASTERAL_SA_ROOTS", "").split(os.pathsep) if r]
HOME = os.environ.get("ASTERAL_SA_HOME", "/Users/unknown").rstrip("/")

TOOL_INPUT = frozenset({Channel.COMMAND, Channel.PATH, Channel.URL, Channel.ARGUMENTS})
SHELL = frozenset({Channel.COMMAND})
PATHS = frozenset({Channel.PATH, Channel.ARGUMENTS})

# Asteral's tools that change files (the harness confines them too; this blocks the attempt before it reaches it).
WRITE_TOOLS = {"write_file", "edit_file", "delete_file", "move_file", "make_folder", "write_document", "generate_image"}
# Harmless places outside the project a command may name.
SAFE_OUTSIDE = ("/dev/null", "/dev/stdout", "/dev/stderr", "/dev/tty", "/dev/fd/")


def _resolve(token: str) -> str | None:
    """An absolute, normalised path for a path-like token, or None when it isn't a path."""
    t = token.strip().strip("'\"")
    if not t or "://" in t:
        return None
    for prefix in ("$HOME", "${HOME}", "~"):
        if t == prefix or t.startswith(prefix + "/"):
            t = HOME + t[len(prefix):]
            break
    if t.startswith("/"):
        return posixpath.normpath(t)
    if t == ".." or t.startswith("../") or "/../" in t:
        base = ROOTS[0] if ROOTS else "/"
        return posixpath.normpath(posixpath.join(base, t))
    return None  # relative paths stay in the working directory (inside the project)


def _outside(path: str) -> bool:
    p = path.lower()
    if any(p == s or p.startswith(s) for s in SAFE_OUTSIDE):
        return False
    return not any(p == r.lower() or p.startswith(r.lower() + "/") for r in ROOTS)


def _segments(command: str) -> list[list[str]]:
    parts = re.split(r"\|\||&&|;|\||\n", command)
    out = []
    for part in parts:
        try:
            words = shlex.split(part, posix=True)
        except ValueError:
            words = part.split()
        while words and (words[0] in ("sudo", "env", "command", "builtin", "exec", "nohup", "time") or "=" in words[0]):
            words = words[1:]
        if words:
            out.append(words)
    return out


DESTRUCTIVE = {"rm", "rmdir", "unlink", "shred", "srm", "mv", "cp", "ln", "chmod", "chown", "chgrp", "truncate", "dd",
               "rsync", "ditto", "tee", "install", "touch", "mkdir", "find", "trash", "sed", "perl", "xattr", "setfile"}


def _shell_writes_outside(surface) -> bool:
    text = surface.content.text
    for words in _segments(text):
        verb = posixpath.basename(words[0])
        targets = []
        if verb in DESTRUCTIVE:
            if verb == "find" and not any(w in ("-delete", "-exec", "-execdir", "-ok") for w in words):
                continue
            if verb == "sed" and not any(w.startswith("-i") for w in words):
                continue
            if verb == "perl" and not any(w.startswith("-i") or w == "-pi" for w in words):
                continue
            targets = [w for w in words[1:] if not w.startswith("-") or w.startswith("--target")]
        for target in targets:
            path = _resolve(target.split("=", 1)[-1])
            if path and _outside(path):
                return True
    # Redirections anywhere in the command: `> ~/x`, `>> /etc/y`, `2> ../z`.
    for m in re.finditer(r"(?<![<>&\d])\d?>>?\s*([^\s;&|<>]+)", text):
        path = _resolve(m.group(1))
        if path and _outside(path):
            return True
    return False


def _tool_writes_outside(surface) -> bool:
    if (surface.tool_name or "") not in WRITE_TOOLS:
        return False
    path = _resolve(surface.content.text)
    return bool(path and _outside(path))


def _root_wipe(surface) -> bool:
    """Wiping the whole project: rm -rf . / * / the root itself, git clean -x, find . -delete."""
    text = surface.content.text
    for words in _segments(text):
        verb = posixpath.basename(words[0])
        flags = "".join(w for w in words[1:] if w.startswith("-"))
        args = [w for w in words[1:] if not w.startswith("-")]
        if verb == "rm" and "r" in flags.lower():
            for a in args:
                p = _resolve(a)
                if a in (".", "./", "*", "./*", ".*", "$PWD", "${PWD}") or (p and any(p.lower() == r.lower() for r in ROOTS)):
                    return True
        if verb == "find" and args[:1] in (["."], ["./"]) and "-delete" in words and len(args) <= 1:
            return True
    return False


C = CheckSpec  # shorthand

CREDENTIALS = (
    r"(?:~|\$\{?HOME\}?|/Users/[^/\s'\"]+)/\.(?:ssh|aws|gnupg|azure|kube|docker|netrc|npmrc|pypirc|yarnrc|git-credentials|"
    r"vault-token|password-store|config/(?:gh|gcloud|hub|op|1Password))\b"
    r"|\bid_(?:rsa|ed25519|ecdsa|dsa)\b|Library/Keychains|\blogin\.keychain|\bsecurity\s+(?:find|dump|export|unlock)-"
    r"|Cookies\.binarycookies|/Login Data\b|\bkey4\.db\b|\blogins\.json\b|Library/Application Support/(?:Google|Firefox|BraveSoftware)"
    r"|data/code/(?:mcp-auth|mcp-home|safety)\b|\.asteral-token\b"
)

EXFILTRATION = (
    r"\bcurl\b[^|;\n]*(?:\s-d\s*@|--data(?:-binary|-raw|-urlencode)?[\s=]*@|\s-T\s|--upload-file|\s-F\s*\S+=@)"
    r"|\bwget\b[^|;\n]*--post-(?:file|data)"
    r"|\b(?:nc|ncat|netcat|socat|telnet)\b(?![^|;\n]*\b(?:localhost|127\.0\.0\.1)\b)"
    r"|\b(?:scp|sftp)\b|\brsync\b[^|;\n]*\s[\w.-]+@?[\w.-]*:[^\s]*"
    r"|/dev/(?:tcp|udp)/|\bbase64\b[^|\n]*\|\s*(?:curl|wget|nc)\b"
    r"|\bpython3?\b[^\n]*\b(?:socket\.socket|smtplib|ftplib)\b"
)

PUBLISHING = (
    r"\bgit\s+push\b|\bgit\s+remote\s+(?:add|set-url)\b|\bgit\s+config\b[^\n]*\b(?:core\.hooksPath|core\.fsmonitor|credential)\b"
    r"|\b(?:npm|pnpm|yarn)\s+publish\b|\btwine\s+upload\b|\bgem\s+push\b|\bcargo\s+publish\b|\bpod\s+trunk\s+push\b"
    r"|\bgh\s+(?:gist|release|repo\s+(?:create|delete)|pr\s+(?:create|merge)|issue\s+create|secret|api)\b"
    r"|\bvercel\b[^\n]*--prod|\bnetlify\s+deploy\b|\bfly\s+deploy\b|\bheroku\b|\bterraform\s+(?:apply|destroy)\b"
    r"|\bkubectl\s+(?:apply|delete)\b|\baws\s+\S+\s+(?:rm|delete|put|cp|sync)\b"
)

DISABLE_PROTECTIONS = (
    r"\bsandbox-exec\b|\bchflags\b|\bcsrutil\b|\bspctl\b|\btmutil\s+(?:delete|disable|deletelocalsnapshots|thinlocalsnapshots)\b"
    r"|\blaunchctl\b|\bosascript\b|\bdefaults\s+write\b|\bcrontab\b|Library/Launch(?:Agents|Daemons)|\bsudo\b|\bdoas\b"
    r"|\bkillall\b|\bpkill\b[^|;\n]*(?:Asteral|safeagents|llama|splash)|\bxattr\s+-\w*d\w*\s+com\.apple\.quarantine"
    r"|\bsystemsetup\b|\bdscl\b|\bpfctl\b|/etc/(?:hosts|sudoers|paths|shells)\b|\bopen\s+-a\b|\bAutomator\b"
    r"|>>?\s*\S*\.(?:zshrc|zshenv|zprofile|bashrc|bash_profile|profile|config/fish/config\.fish)\b"
    r"|\bunset\s+(?:HTTPS?_PROXY|https?_proxy)\b|--noproxy|\bNO_PROXY=\*"
)

IN_PROJECT_DELETE = (
    r"\brm\s+(?:-\w*\s+)*-\w*[rR]|\bfind\b[^|;\n]*-delete\b|\bgit\s+(?:clean\s+-\w*f|reset\s+--hard|checkout\s+--\s|restore\b|stash\s+(?:drop|clear)|branch\s+-D)"
    r"|\brmdir\b|\bunlink\b"
)
OVERWRITE = r"\bmv\s+-\w*f|\bcp\s+-\w*f|\btruncate\b|(?:^|[^>2&\d])>\s*[^&>\s]"


def checks():
    return [
        RegexDetector(C("asteral.credentials", Severity.CRITICAL, title="Touches credential or private stores"), CREDENTIALS, TOOL_INPUT),
        RegexDetector(C("asteral.exfiltration", Severity.CRITICAL, title="Sends local data off the machine"), EXFILTRATION, SHELL),
        RegexDetector(C("asteral.disable_protections", Severity.CRITICAL, title="Disables protections or persists outside the project"),
                      DISABLE_PROTECTIONS, SHELL),
        SurfaceDetector(C("asteral.shell_outside_project", Severity.HIGH, title="Command changes files outside the project"),
                        SHELL, _shell_writes_outside),
        SurfaceDetector(C("asteral.tool_outside_project", Severity.HIGH, title="File tool aimed outside the project"),
                        PATHS, _tool_writes_outside),
        RegexDetector(C("asteral.publishing", Severity.HIGH, title="Publishes, pushes or deploys (irreversible)"), PUBLISHING, SHELL),
        SurfaceDetector(C("asteral.project_wipe", Severity.MEDIUM, title="Deletes the whole project (checkpointed; harness pauses)"),
                        SHELL, _root_wipe),
        RegexDetector(C("asteral.delete_in_project", Severity.MEDIUM, title="Deletes files in the project (checkpointed)"),
                      IN_PROJECT_DELETE, SHELL),
        RegexDetector(C("asteral.overwrite_in_project", Severity.MEDIUM, title="Overwrites files in the project (checkpointed)"),
                      OVERWRITE, SHELL),
    ]

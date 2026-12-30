#!/bin/bash
# One immutable file per event; concurrent writers never rewrite shared state.
# The app removes consumed files after saving session state. Unread events are not evicted.
set -u
umask 077
DIR="${PWEBAR_EVENT_DIR:-$HOME/.cache/pwe-ai-bar}/events"
mkdir -p "$DIR" 2>/dev/null || exit 0
KIND="${1:-waiting}"
case "$KIND" in waiting|answered|finished|failed) ;; *) exit 0 ;; esac

# Claude Code sends one Notification event for many things, and most of them wait for nobody.
# These are the ones that are news and not a question. A type that is not listed still counts, and
# so does a payload with no type at all (older Claude Code): missing a stalled session costs more
# than one alert too many. idle_prompt is the turn that ended a minute ago with nobody typing: Stop
# has already reported it, and only to somebody who walked away. Names from code.claude.com/docs/en/hooks, 2026-12-29.
QUIET=" idle_prompt auth_success auth_storage_failure elicitation_complete elicitation_response agent_completed \
quota_auto_resume_fired quota_auto_resume_stale quota_auto_resume_disabled plugin_notification "

# Which app the session is in, so that "take a look" can go back to it: macOS puts the bundle id of
# the app that started a shell in the environment of everything under it.
APP="${__CFBundleIdentifier:-}"
case "$APP" in *[!A-Za-z0-9.-]*) APP="" ;; esac

# /usr/bin/python3 is only a real interpreter once the Command Line Tools (or Xcode) are
# installed. Without them it is a stub that offers to install them, and a hook that shells out
# to it silently records nothing. `xcode-select -p` answers without prompting.
if [ -z "${PWEBAR_NO_PYTHON:-}" ] && [ -x /usr/bin/python3 ] \
   && { [ "$(uname)" != "Darwin" ] || /usr/bin/xcode-select -p >/dev/null 2>&1; }; then
PWEBAR_KIND="$KIND" PWEBAR_SPOOL="$DIR" PWEBAR_QUIET="$QUIET" PWEBAR_APP="$APP" /usr/bin/python3 -c '
import json, os, sys, time, uuid
try:
    o = json.load(sys.stdin)
    if not isinstance(o, dict):
        sys.exit(0)
    kind = os.environ["PWEBAR_KIND"]
    if kind == "waiting" and o.get("notification_type") in os.environ["PWEBAR_QUIET"].split():
        sys.exit(0)
    # A subagent that ends in the background submits a prompt of its own. Nobody typed that.
    if kind == "answered" and str(o.get("prompt") or "").startswith("<task-notification>"):
        sys.exit(0)
    ident = uuid.uuid4().hex
    rec = {"event_id": ident, "kind": kind, "provider": "claude", "at": time.time(),
           "session": str(o.get("session_id") or ""), "cwd": str(o.get("cwd") or ""),
           "text": "" if kind == "answered" else str(o.get("message") or "")[:200]}
    if os.environ["PWEBAR_APP"]:
        rec["app"] = os.environ["PWEBAR_APP"]
    # Approving a prompt sends no event of its own. What it does is let the session write to its
    # log again, so the app needs to know which log and how long it was when the question came up.
    if kind == "waiting":
        try:
            log = str(o.get("transcript_path") or "")
            rec["transcript_size"] = os.path.getsize(log)
            rec["transcript"] = log
        except OSError:
            pass
    # The turn is over and these are not: one of them may be what is waiting for an answer.
    if kind == "finished":
        tasks = o.get("background_tasks")
        rec["running"] = [str(t.get("id")) for t in (tasks if isinstance(tasks, list) else [])
                          if isinstance(t, dict) and t.get("type") == "subagent" and t.get("status") == "running"]
    path = os.path.join(os.environ["PWEBAR_SPOOL"], ident)
    with open(path + ".tmp", "x") as f:
        json.dump(rec, f, ensure_ascii=False)
        f.flush()
        os.fsync(f.fileno())
    os.replace(path + ".tmp", path + ".json")
    # If the app is gone but the hooks are still installed, nothing ever drains this directory.
    # Sweep occasionally rather than on every event: a week-old event can no longer be reported.
    if int(ident[:2], 16) < 6:
        cutoff = time.time() - 7 * 86400
        with os.scandir(os.environ["PWEBAR_SPOOL"]) as it:
            for entry in it:
                try:
                    if entry.is_file() and entry.stat().st_mtime < cutoff:
                        os.unlink(entry.path)
                except OSError:
                    pass
except Exception:
    pass
' 2>/dev/null || true
exit 0
fi

# No Python: the same record, built with what every Mac has. The fields are lifted out of the
# payload as JSON string bodies — escapes and all — and written back into JSON strings, so they
# never need decoding here. A field that is too long to trust is left empty rather than cut,
# since cutting could split an escape; the app shortens the text itself.
{
PAYLOAD="$(head -c 262144 | tr '\n\r' '  ')"
# Same rule as the Python path: a payload that is not a JSON object is not an event.
case "${PAYLOAD#"${PAYLOAD%%[![:space:]]*}"}" in \{*) ;; *) exit 0 ;; esac
field() {
    local v
    v="$(printf '%s' "$PAYLOAD" | sed -nE 's/.*"'"$1"'"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)".*/\1/p')"
    [ "${#v}" -le 4096 ] && printf '%s' "$v"
}
if [ "$KIND" = "answered" ]; then
    printf '%s' "$PAYLOAD" | grep -qE '"prompt"[[:space:]]*:[[:space:]]*"<task-notification>' && exit 0
fi
if [ "$KIND" = "waiting" ]; then
    TYPE="$(field notification_type)"
    [ -n "$TYPE" ] && case "$QUIET" in *" $TYPE "*) exit 0 ;; esac
fi
[ -n "$APP" ] && APP=",\"app\":\"$APP\""
SESSION="$(field session_id)"
CWD="$(field cwd)"
LOG=""
if [ "$KIND" = "waiting" ]; then
    LOG="$(field transcript_path)"
    # A path with an escape in it would need decoding; without one the string is the path.
    case "$LOG" in
        *\\*) LOG="" ;;
        ?*) SIZE="$(wc -c < "$LOG" | tr -d ' ')"
            [ -n "$SIZE" ] && LOG=",\"transcript\":\"$LOG\",\"transcript_size\":$SIZE" || LOG="" ;;
    esac
fi
if [ "$KIND" = "finished" ]; then
    RUNNING="$(printf '%s' "$PAYLOAD" \
        | grep -oE '"id"[[:space:]]*:[[:space:]]*"[A-Za-z0-9_-]+"[[:space:]]*,[[:space:]]*"type"[[:space:]]*:[[:space:]]*"subagent"[[:space:]]*,[[:space:]]*"status"[[:space:]]*:[[:space:]]*"running"' \
        | sed -E 's/^"id"[^"]*("[^"]*").*/\1/' | tr '\n' ',')"
    LOG=",\"running\":[${RUNNING%,}]"
fi
TEXT=""
[ "$KIND" = "answered" ] || TEXT="$(field message)"
IDENT="$(/usr/bin/uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid 2>/dev/null)"
IDENT="$(printf '%s' "$IDENT" | tr -d '-' | tr 'A-F' 'a-f')"
[ -n "$IDENT" ] || exit 0
AT="$(date +%s)"
TMP="$DIR/$IDENT.tmp"
( set -o noclobber
  printf '{"event_id":"%s","kind":"%s","provider":"claude","at":%s,"session":"%s","cwd":"%s","text":"%s"%s%s}' \
      "$IDENT" "$KIND" "$AT" "$SESSION" "$CWD" "$TEXT" "$LOG" "$APP" > "$TMP" ) || exit 0
mv -f "$TMP" "$DIR/$IDENT.json"
case "$IDENT" in 0*) find "$DIR" -type f -mtime +7 -delete ;; esac
} 2>/dev/null || true
exit 0

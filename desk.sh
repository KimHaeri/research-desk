#!/bin/zsh
# Start, stop or check the Research Desk in the background. Runs on macOS, Linux and WSL.
#   ./desk.sh            start (if needed) and open http://localhost:8770
#   ./desk.sh stop | restart | status
#   From the app or an agent, restart with: curl -s -X POST localhost:8770/api/restart
#   (waits until no agent turn is running, so no reply is cut off)
#   ./desk.sh lid on     keep the computer awake with the lid closed, so workers keep running
#   ./desk.sh lid off
# While the server runs, the computer is kept from idle sleep (macOS: caffeinate; Linux: systemd-inhibit;
# WSL: Windows is told the system is in use every few minutes). Output: local/server.log

APP="${0:A:h}"
QUIET="${2:-}"   # "quiet": do not open the browser (restart requested from the app)
PORT="${DESK_PORT:-8770}"
URL="http://localhost:$PORT"
LOG="$APP/local/server.log"

case "$(uname -s)" in
  Darwin) OS=mac ;;
  *) if [[ -n "$WSL_DISTRO_NAME" ]] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then OS=wsl; else OS=linux; fi ;;
esac
have() { command -v "$1" >/dev/null 2>&1 }

running() { lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t >/dev/null 2>&1 }
pid() { lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1 }

open_url() {
  case $OS in
    mac) open "$1" ;;
    wsl) if have wslview; then wslview "$1"
         else (cd /mnt/c 2>/dev/null; cmd.exe /c start "" "$1" >/dev/null 2>&1); fi ;;
    linux) if have xdg-open; then xdg-open "$1" >/dev/null 2>&1 &!
           else echo "Open $1 in your browser."; fi ;;
  esac
}

# Keep the computer from idle sleep while the server (pid $1) runs.
keep_awake() {
  local p="$1"
  case $OS in
    mac) caffeinate -i -w "$p" &! ;;
    linux) have systemd-inhibit && systemd-inhibit --what=idle:sleep --who="Research Desk" \
             --why="agents and job polling" tail --pid="$p" -f /dev/null >/dev/null 2>&1 &! ;;
    wsl) have powershell.exe && (
           cd /mnt/c 2>/dev/null
           while kill -0 "$p" 2>/dev/null; do
             # ES_SYSTEM_REQUIRED: resets Windows' idle-sleep timer once
             powershell.exe -NoProfile -NonInteractive -Command '$s=Add-Type -Name P -Namespace W -PassThru -MemberDefinition "[DllImport(\"kernel32.dll\")] public static extern uint SetThreadExecutionState(uint f);"; [void]$s::SetThreadExecutionState(1)' >/dev/null 2>&1
             sleep 240
           done) >/dev/null 2>&1 &! ;;
  esac
}

start() {
  if running; then echo "Research Desk is already running: $URL"; else
    mkdir -p "$APP/local"
    cd "$APP" && DESK_PORT="$PORT" nohup python3 server/serve.py >"$LOG" 2>&1 &!
    for i in {1..20}; do running && break; sleep 0.25; done
    running || { echo "It didn't start. Last lines of $LOG:" >&2; tail -n 20 "$LOG" >&2; exit 1 }
    keep_awake "$(pid)"
    echo "Research Desk running: $URL"
  fi
  [[ "$QUIET" == quiet ]] || open_url "$URL"
}
stop() { running && kill "$(pid)" && echo "Stopped." || echo "Not running." }

# SSH hosts of the enabled clusters in config/clusters.json (falls back to the usual three).
hosts() {
  python3 - "$APP/config/clusters.json" 2>/dev/null <<'EOF' || print -l delta dtai babel
import json, sys
for c in json.load(open(sys.argv[1]))["clusters"].values():
    if c.get("host") and not c.get("disabled"):
        print(c["host"])
EOF
}
clusters() {
  for h in $(hosts); do
    if ssh -O check "$h" 2>/dev/null; then echo "  $h: connected"; else echo "  $h: not connected (run: ssh $h)"; fi
  done
}

LIDPID="$APP/local/lid.pid"
lid() {
  case "$OS:$1" in
    mac:on) sudo pmset -a disablesleep 1 && echo "The computer stays awake with the lid closed. Undo: ./desk.sh lid off" ;;
    mac:off) sudo pmset -a disablesleep 0 && echo "Lid close sleeps the computer again." ;;
    linux:on)
      have systemd-inhibit || { echo "systemd-inhibit not found: set HandleLidSwitch=ignore in /etc/systemd/logind.conf instead." >&2; return 1 }
      [[ -f $LIDPID ]] && kill -0 "$(<$LIDPID)" 2>/dev/null && { echo "Already on. Undo: ./desk.sh lid off"; return }
      mkdir -p "$APP/local"
      nohup systemd-inhibit --what=handle-lid-switch:sleep --who="Research Desk" --why="keep workers running" \
        sleep infinity >/dev/null 2>&1 &!
      echo $! >"$LIDPID"
      echo "Lid close no longer sleeps the computer. Undo: ./desk.sh lid off" ;;
    linux:off)
      [[ -f $LIDPID ]] && kill "$(<$LIDPID)" 2>/dev/null; rm -f "$LIDPID"
      echo "Lid close sleeps the computer again." ;;
    # Windows power plan, lid action on AC and battery: 0 = do nothing, 1 = sleep (the default)
    wsl:on|wsl:off)
      local v=0; [[ $1 == off ]] && v=1
      (cd /mnt/c 2>/dev/null
       powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION $v &&
       powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION $v &&
       powercfg.exe /setactive SCHEME_CURRENT) >/dev/null ||
        { echo "powercfg failed: change 'When I close the lid' in Windows power settings instead." >&2; return 1 }
      [[ $1 == on ]] && echo "Windows stays awake with the lid closed. Undo: ./desk.sh lid off" \
                     || echo "Lid close sleeps Windows again." ;;
    *) echo "usage: ./desk.sh lid on|off" ;;
  esac
}

case "${1:-start}" in
  start) start ;;
  stop) stop ;;
  restart) stop; sleep 0.5; start ;;
  status) running && echo "Running: $URL (pid $(pid))" || echo "Not running."; clusters ;;
  lid) lid "$2" ;;
  *) echo "usage: ./desk.sh [start|stop|restart|status|lid on|lid off]" ;;
esac

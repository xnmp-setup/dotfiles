#!/usr/bin/env bash
# Behaviour of ~/.local/bin/battery-notify against a fake sysfs and notify-send.
set -u
script="$(cd "$(dirname "$0")/.." && pwd)/dot_local/bin/executable_battery-notify"
tmp=$(mktemp -d)
watcher=
trap '[[ -z $watcher ]] || kill "$watcher" 2>/dev/null; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/sys" "$tmp/run"
cat >"$tmp/bin/notify-send" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$LOG"
echo 7
STUB
chmod +x "$tmp/bin/notify-send"
export LOG="$tmp/log" PATH="$tmp/bin:$PATH" XDG_RUNTIME_DIR="$tmp/run"
export BATTERY_NOTIFY_SYSFS="$tmp/sys"
failures=0

battery() { # name capacity status
    mkdir -p "$tmp/sys/$1"
    echo "$2" >"$tmp/sys/$1/capacity"
    echo "$3" >"$tmp/sys/$1/status"
}
sent() { [[ -f $LOG ]] && wc -l <"$LOG" | tr -d ' ' || echo 0; }
check() { # label expected
    [[ $(sent) == "$2" ]] || { echo "FAIL: $1 (sent $(sent), want $2)"; failures=1; }
}
once() { # label expected
    rm -f "$LOG"
    BATTERY_NOTIFY_ONCE=1 "$script" || { echo "FAIL: $1 (exit $?)"; failures=1; }
    check "$1" "$2"
}

once "no battery" 0
battery BAT0 31 Discharging;   once "above threshold" 0
battery BAT0 30 Discharging;   once "at threshold" 1
grep -q -- "--urgency=critical.*Battery at 30%" "$LOG" || { echo "FAIL: message"; failures=1; }
battery BAT0 10 Charging;      once "charging" 0
battery BAT0 10 "Not charging"; once "plugged, not charging" 0
battery BAT0 "" Discharging;   once "empty capacity" 0
battery BAT0 junk Discharging; once "malformed capacity" 0
battery BAT0 10 Discharging
battery BAT1 90 Unknown;       once "two batteries averaging high" 0
rm -rf "$tmp/sys/BAT1"
battery hidpp_battery_0 5 Discharging
battery BAT0 80 Discharging;   once "peripheral battery ignored" 0

# Across time: once per discharge, again after a recharge.
rm -f "$LOG"
battery BAT0 25 Discharging
BATTERY_NOTIFY_INTERVAL=0.1 "$script" &
watcher=$!
sleep 1;                       check "one card per discharge" 1
battery BAT0 25 Charging;      sleep 1
battery BAT0 20 Discharging;   sleep 1; check "re-armed by charging" 2
tail -n 1 "$LOG" | grep -q -- "--replace-id=7" || { echo "FAIL: replaces old card"; failures=1; }

((failures)) || echo "PASS"
exit "$failures"

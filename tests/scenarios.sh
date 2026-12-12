#!/bin/sh
set -eu
bin=${1:-./build/mini32}
count=0
expect() {
    name=$1
    expected=$2
    shift 2
    result=$("$bin" --simulate "$@")
    last=$(printf '%s\n' "$result" | tail -1)
    case "$last" in
        *"$expected"*) count=$((count+1)); printf 'PASS %s\n' "$name";;
        *) printf 'FAIL %s\n%s\nexpected %s\n' "$name" "$result" "$expected" >&2; exit 1;;
    esac
}
idle='待机 owned=0 created=0 dropped=0 restore=0'
gone='待机 owned=0 created=1 dropped=1 restore=0'
live='保持中 owned=32 created=1 dropped=0 restore=0'
expect default "$idle" +60
expect physical "$idle" physical start +60
expect alien-virtual "$idle" foreign start
expect unknown "$idle" badscan start
expect no-outputs "$live" empty start +1 keep
expect placeholder "$live" placeholder start +1 keep
expect mode '1920×1280  /  3840×2560 px  60.00 Hz' start +1
expect idempotent "$live" start start start keep start +120
expect rejection "$gone" fail start
expect rejection-retry '保持中 owned=32 created=2 dropped=1' fail start ok start +1 keep
expect low-resolution "$gone" wrong start +10
expect wrong-rate "$gone" slow start +10
expect unknown-rate '刷新率未知' zero start +10 keep
expect unknown-manual-only "$live" zero start +10 keep toggle
expect timeout "$gone" start +46
expect edge '待确认' start +45
expect double-stop "$gone" start +1 keep stop stop
expect hotplug "$gone" start +1 keep physical +60
expect during-creation "$gone" start physical
expect mirrored "$gone" start +1 keep mirror
expect brief-loss "$live" start +1 keep lost +5 ok
expect persistent-loss "$gone" start +1 keep lost +10
expect reconnect-model "$live" start +1 keep +3600
expect drift "$gone" start +1 keep slow +10
expect read-error "$gone" start +1 keep badscan +10
expect restart-off "$gone" start +1 keep reopen +60
expect toggle-unavailable "$gone" start +1 toggle keep reopen +60
expect countdown '即将恢复 owned=0 created=1 dropped=1 restore=1' start +1 keep toggle reopen +14
expect cancel "$gone" start +1 keep toggle reopen +3 stop +60
expect restore '保持中 owned=32 created=2 dropped=1 restore=1' start +1 keep toggle reopen +16
expect restore-blocked "$gone" start +1 keep toggle reopen physical +30
expect restore-failure '待机 owned=0 created=2 dropped=2 restore=0' start +1 keep toggle reopen fail +30
expect restore-unknown '待机 owned=0 created=2 dropped=2 restore=0' start +1 keep toggle reopen zero +30
expect restore-stop "$gone" start +1 keep toggle stop reopen +60
expect save-fails "$live" start +1 keep nosave toggle
expect disarm-fails '待机 owned=0 created=1 dropped=1 restore=1' start +1 keep toggle reopen nosave +30
if "$bin" --simulate typo >/dev/null 2>&1; then exit 1; fi
printf 'PASS invalid input\n%d scenarios passed (simulation only)\n' "$((count+1))"

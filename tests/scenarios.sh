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

# Six sizes in 30 directed switches. Keep each expected ID independent of the app.
profiles='ipad ipad-900 huawei huawei-1064 shenzhou shenzhou-900'
expected_id() {
    case $1 in
        ipad) echo 33;; ipad-900) echo 36;;
        huawei) echo 32;; huawei-1064) echo 37;;
        shenzhou) echo 34;; shenzhou-900) echo 35;;
        *) exit 1;;
    esac
}
expect ipad-900-mode '1296×900  /  2592×1800 px  60.00 Hz' ipad-900 +1
expect huawei-1064-mode '1596×1064  /  3192×2128 px  60.00 Hz' huawei-1064 +1
expect shenzhou-900-mode '1600×900  /  3200×1800 px  60.00 Hz' shenzhou-900 +1
expect ipad-mode '1584×1100  /  3168×2200 px  60.00 Hz' ipad +1
expect shenzhou-mode '1920×1080  /  3840×2160 px  60.00 Hz' shenzhou +1
for screen in $profiles; do
    did=$(expected_id "$screen")
    expect "physical-$screen" "$idle" physical "$screen" +60
    expect "foreign-$screen" "$idle" foreign "$screen" +60
    expect "reject-1x-$screen" "$gone" wrong "$screen" +10
    expect "reselect-$screen" "保持中 owned=$did created=1 dropped=0" "$screen" +1 keep "$screen" +90
    expect "restore-$screen" "保持中 owned=$did created=2 dropped=1 restore=1 profile=$screen " \
        "$screen" +1 keep toggle reopen +16
    for other in $profiles; do
        if [ "$other" = "$screen" ]; then continue; fi
        expect "$other-to-$screen" "待确认 owned=$did created=2 dropped=1 restore=0 profile=$screen " \
            "$other" +1 keep "$screen" +1
        expect "$screen-back-from-$other" "保持中 owned=$did created=3 dropped=2 restore=0 profile=$screen " \
            "$screen" +1 keep "$other" +1 keep "$screen" +90
    done
done
expect all-three '保持中 owned=33 created=4 dropped=3 restore=0 profile=ipad' \
    ipad +1 keep huawei +1 keep shenzhou +1 keep ipad +60
expect change-trial '待确认 owned=34 created=2 dropped=1' ipad +1 shenzhou +1
expect trial-not-confirmation '待确认 owned=33 created=3 dropped=2' ipad +1 huawei +1 keep ipad +2
expect trial-expiry '待机 owned=0 created=2 dropped=2 restore=0' ipad +1 keep toggle shenzhou +46
expect trial-reset-by-stop '待确认 owned=33 created=2 dropped=1' ipad +1 keep stop ipad +1
expect busy-click '待确认 owned=33 created=1 dropped=0' ipad huawei +1
expect switch-lag '切换中 owned=0 created=1 dropped=1 restore=0 profile=ipad' \
    start +1 keep toggle lag ipad shenzhou +9
expect switch-released '保持中 owned=33 created=2 dropped=1' start +1 keep lag ipad +3 ok +1 keep
expect switch-timeout "$gone" start +1 keep lag ipad +10 ok +60
expect switch-stop "$gone" start +1 keep toggle lag ipad stop ok +60
expect switch-quit "$gone" start +1 keep toggle lag ipad reopen ok +60
for conflict in physical foreign mirror badscan; do
    expect "switch-$conflict" "$gone" start +1 keep toggle lag ipad "$conflict" ok +60
done
expect switch-failure '待机 owned=0 created=2 dropped=2 restore=0' start +1 keep toggle fail ipad ok +60
expect switch-wrong '待机 owned=0 created=2 dropped=2 restore=0' start +1 keep shenzhou wrong +10
expect switch-hotplug '待机 owned=0 created=2 dropped=2 restore=0' start +1 keep shenzhou physical +60
expect switch-disarm-fails '保持中 owned=32 created=1 dropped=0 restore=1' start +1 keep toggle nosave ipad
expect switch-restore '保持中 owned=34 created=3 dropped=2 restore=1 profile=shenzhou' \
    ipad +1 keep toggle shenzhou +1 keep reopen +16
expect switch-unconfirmed-reopen '待机 owned=0 created=2 dropped=2 restore=0' \
    ipad +1 keep toggle shenzhou +1 reopen +60
expect switch-unknown-rate '保持中 owned=34 created=2 dropped=1 restore=0' \
    ipad +1 keep toggle shenzhou zero +10 keep
expect return-must-recheck '待机 owned=0 created=3 dropped=3 restore=0' \
    shenzhou +1 keep ipad +1 keep shenzhou wrong +10

# Coexistence is opt-in and the original, non-mirrored primary stays in place.
expect coexist-opt-in "$idle" physical coexist +60
expect coexist-off "$idle" physical coexist coexist ipad
expect coexist-foreign "$idle" foreign coexist huawei
expect coexist-ambiguous "$idle" physical extra coexist huawei
expect coexist-mirrored "$idle" physical hostmirror coexist ipad
expect coexist-stale "$idle" physical coexist replace huawei
expect coexist-unplug-before "$idle" physical coexist empty huawei
expect coexist-no-headless-upgrade "$gone" start +1 keep coexist physical
for screen in $profiles; do
    did=$(expected_id "$screen")
    expect "coexist-$screen" "保持中 owned=$did created=1 dropped=0 restore=0 profile=$screen host=9 online=2" \
        physical coexist "$screen" +4 keep "$screen" +60
    expect "coexist-1x-$screen" "$gone" physical coexist reverse wrong "$screen" +13
    for other in $profiles; do
        if [ "$other" = "$screen" ]; then continue; fi
        expect "coexist-$other-to-$screen" "保持中 owned=$did created=2 dropped=1 restore=0 profile=$screen host=9 online=2" \
            physical coexist reverse "$other" +4 keep "$screen" +4 keep
    done
done
expect coexist-return '保持中 owned=33 created=4 dropped=3 restore=0 profile=ipad host=9 online=2' \
    physical coexist ipad +1 keep huawei +4 keep shenzhou +4 keep ipad +60
expect coexist-stop 'host=0 online=1' physical coexist ipad +1 keep stop
expect coexist-old-main '#9 主屏' physical coexist huawei +1 keep stop
expect coexist-expiry "$gone" physical coexist ipad +46
expect coexist-disarm '保持中 owned=32 created=1 dropped=0 restore=1' \
    physical coexist huawei +1 keep toggle nosave ipad
expect coexist-wait '切换中 owned=0 created=1 dropped=1' physical coexist ipad +1 keep lag huawei +9
expect coexist-resume '保持中 owned=32 created=2 dropped=1' physical coexist ipad +1 keep lag huawei +3 retired +4 keep
expect coexist-timeout "$gone" physical coexist ipad +1 keep lag huawei +10 retired +60
expect coexist-failure '待机 owned=0 created=2 dropped=2 restore=0' physical coexist ipad +1 keep fail huawei +60
for conflict in empty replace extra mirror hostmirror takeover newid; do
    expect "coexist-live-$conflict" "$gone" physical coexist ipad +1 keep toggle "$conflict" +15
    expect "coexist-switch-$conflict" "$gone" physical coexist ipad +1 keep lag huawei "$conflict" retired +15
done
expect coexist-own-rate 'restore=1 profile=ipad host=9 online=2' physical reverse host30 coexist ipad +1 keep toggle
expect coexist-unknown 'restore=0 profile=ipad host=9 online=2' physical reverse coexist zero ipad +10 keep toggle
expect coexist-no-restore "$gone" physical coexist huawei +1 keep reopen +20
expect coexist-restore '保持中 owned=34 created=3 dropped=2 restore=1 profile=shenzhou host=10 online=2' \
    physical coexist huawei +1 keep toggle shenzhou +4 keep reopen newid reverse +19
expect coexist-restore-missing "$gone" physical coexist ipad +1 keep toggle reopen empty +20
expect coexist-restore-replaced "$gone" physical coexist ipad +1 keep toggle reopen replace +20
expect coexist-restore-cancel "$gone" physical coexist ipad +1 keep toggle reopen +2 stop +20
expect coexist-unconfirmed "$gone" physical coexist ipad +1 keep stop huawei +60
# A manual coexistence attempt can see a transient host reconfiguration.
# Verification can wait, but it must not change screens, save or retry.
for glitch in takeover inactive hostmirror mirror empty; do
    expect "settle-$glitch" "$live profile=huawei host=9 online=2" \
        physical coexist huawei "$glitch" +2 stable keep +60
    expect "settle-expiry-$glitch" "$gone profile=- host=9" \
        physical coexist huawei "$glitch" +3 stable +60
done
expect settle-no-early-keep '核验中 owned=32 created=1 dropped=0 restore=0' \
    physical coexist huawei takeover keep toggle ipad +2
expect settle-trial-transient "$live" physical coexist huawei +1 takeover keep stable keep
expect settle-live-immediate "$gone" physical coexist huawei +1 keep takeover
expect settle-stop "$gone profile=- host=0" physical coexist huawei takeover stop stable +60
expect settle-automatic-strict '待机 owned=0 created=2 dropped=2 restore=0' \
    physical coexist huawei +1 keep toggle reopen +15 takeover
for conflict in extra replace newid; do
    expect "settle-strict-$conflict" "$gone" physical coexist huawei takeover "$conflict"
done
expect keep-host-on-failure "$gone profile=- host=9 online=1" physical coexist fail huawei stable +60
expect keep-host-expired "$gone profile=- host=9 online=1" physical coexist huawei +46
expect keep-host-bad-mode "$gone profile=- host=9 online=1" physical coexist wrong huawei +10
expect keep-host-stale "$gone" physical coexist fail huawei stable newid ipad
expect keep-host-cancel "$gone profile=- host=0" physical coexist fail huawei stable coexist ipad
expect keep-host-manual-retry '保持中 owned=32 created=2 dropped=1 restore=0 profile=huawei host=9' \
    physical coexist fail huawei stable huawei +1 keep
expect keep-host-reopen "$gone profile=- host=0" physical coexist fail huawei stable reopen +60
expect diag-mode '1920×1280  /  1920×1280 px' physical coexist wrong huawei +10 stable +30 diagnostic
expect diag-rate '30.00 Hz' physical coexist slow huawei +10 stable diagnostic
expect diag-mirror '原主屏处于镜像模式' physical coexist huawei hostmirror +3 stable diagnostic
expect diag-takeover '原屏失去主屏地位' physical coexist huawei takeover +3 stable diagnostic
expect diag-creation 'applySettings' physical coexist fail huawei stable diagnostic
expect diag-timeout '45 秒内未点' physical coexist huawei +46 diagnostic
expect diag-scan '读取显示列表失败' physical coexist huawei badscan +10 stable diagnostic
# The OS has already formed a two-display mirror. Never configure a mirror.
expect pair-prompt '保留同屏' physical coexist huawei pair +10
expect pair-check-no-keep '待确认' physical coexist pair huawei keep
expect pair-last-second '待确认' physical coexist pair huawei +45
expect pair-timeout "$gone profile=- host=9 online=1" physical coexist pair huawei +46
expect pair-timeout-message '未点「保留同屏」' physical coexist pair huawei +46 diagnostic
expect pair-keep '已保留同屏' physical coexist pair huawei +44 keep +120
expect pair-fallback "$live" physical coexist pair unlinked huawei +1 keep
expect pair-wrong-peer "$gone" physical coexist pair badpeer huawei +3
expect pair-no-headless "$gone" huawei +1 keep physical pair
expect pair-no-upgrade "$gone" physical coexist huawei +1 keep pair
expect pair-live-loss "$gone" physical coexist pair huawei +1 keep stable
expect pair-live-stop "$gone profile=- host=0 online=1" physical coexist pair huawei +1 keep stop
expect pair-extra "$gone" physical coexist pair huawei extra
expect pair-mismatch "$gone" physical coexist pair huawei replace
expect pair-stale-id "$gone" physical coexist pair huawei newid
expect pair-scan "$gone" physical coexist pair huawei badscan +10
expect pair-unknown-rate "$gone" physical coexist zero pair huawei +10
expect pair-invalid-rate "$gone" physical coexist slow pair huawei +10
expect pair-no-expiry-reset "$gone" physical coexist huawei +1 +37 pair +8
expect pair-wait '切换中 owned=0 created=1 dropped=1' physical coexist pair huawei +1 keep lag ipad +8
expect pair-next '保持中 owned=33 created=2 dropped=1' physical coexist pair huawei +1 keep lag ipad +3 retired +4 keep
expect pair-linger-timeout "$gone" physical coexist pair huawei +1 keep lag ipad +10 retired +60
expect pair-linger-extra "$gone" physical coexist pair huawei +1 keep lag ipad extra retired +60
expect pair-disarm '待机 owned=0 created=2 dropped=2 restore=0' physical coexist pair huawei +1 keep toggle reopen stable +30
expect pair-restore '保持中 owned=32 created=2 dropped=1 restore=1' physical coexist pair huawei +1 keep toggle reopen +16
expect pair-no-extended-upgrade '待机 owned=0 created=2 dropped=2 restore=0' physical coexist huawei +1 keep toggle reopen pair +30
expect pair-reconfirm '待确认 owned=32 created=3 dropped=2' physical coexist huawei +1 keep ipad +4 keep huawei pair +10
expect pair-roundtrip '保持中 owned=32 created=4 dropped=3' physical coexist pair huawei +1 keep ipad +4 keep shenzhou +4 keep huawei +50
for screen in $profiles; do
    expect "pair-$screen" '已保留同屏' physical coexist reverse pair "$screen" +4 keep +60
    expect "pair-1x-$screen" "$gone" physical coexist wrong pair "$screen" +13
    for other in $profiles; do
        if [ "$other" = "$screen" ]; then continue; fi
        expect "pair-$other-to-$screen" "created=2 dropped=1 restore=0 profile=$screen host=9 online=2 | 已保留同屏" \
            physical coexist reverse pair "$other" +4 keep "$screen" +4 keep
    done
done
# Every device must switch sizes with the same simulated mirror partner.
for large in ipad-900 huawei-1064 shenzhou-900; do
    standard=${large%-*}
    std_id=$(expected_id "$standard")
    big_id=$(expected_id "$large")
    expect "$large-pair-trial" "待确认 owned=$big_id created=2 dropped=1 restore=0 profile=$large host=9 online=2" \
        physical coexist pair "$standard" +4 keep "$large" +4
    expect "$large-pair-back" "保持中 owned=$std_id created=3 dropped=2 restore=0 profile=$standard host=9 online=2" \
        physical coexist pair "$standard" +4 keep "$large" +4 keep "$standard" +60
    expect "$large-pair-lag" '切换中 owned=0 created=1 dropped=1' \
        physical coexist pair "$standard" +4 keep lag "$large" +9
    expect "$large-pair-retired" "保持中 owned=$big_id created=2 dropped=1" \
        physical coexist pair "$standard" +4 keep lag "$large" +3 retired +4 keep
    expect "$large-pair-timeout" "$gone" \
        physical coexist pair "$standard" +4 keep lag "$large" +10 retired +60
    expect "$large-pair-restore" "保持中 owned=$big_id created=3 dropped=2 restore=1 profile=$large " \
        physical coexist pair "$standard" +4 keep toggle "$large" +4 keep reopen +19
    expect "$standard-pair-restore" "保持中 owned=$std_id created=3 dropped=2 restore=1 profile=$standard " \
        physical coexist pair "$large" +4 keep toggle "$standard" +4 keep reopen +19
    expect "$large-pair-expiry" '待机 owned=0 created=2 dropped=2 restore=0' \
        physical coexist pair "$standard" +4 keep toggle "$large" +49
    expect "$large-pair-no-retry" '待机 owned=0 created=2 dropped=2 restore=0' \
        physical coexist pair "$standard" +4 keep fail "$large" +60
    expect "$large-pair-30hz" "$gone" physical coexist pair slow "$large" +13
done
expect all-large-mirror '保持中 owned=36 created=4 dropped=3 restore=0 profile=ipad-900 host=9 online=2' \
    physical coexist pair ipad-900 +1 keep huawei-1064 +4 keep shenzhou-900 +4 keep ipad-900 +60
# Hisense + Shenzhou: create virtual main + layout TV as side (no DIRECT/mode write).
waiting='等待主屏稳定 owned=0 created=1 dropped=1 restore=0'
tvComp9='保持中 owned=34 created=1 dropped=0 restore=0 profile=shenzhou host=9 online=2'
tvComp9Big='保持中 owned=35 created=1 dropped=0 restore=0 profile=shenzhou-900 host=9 online=2'
directOther='直用主屏 owned=0 created=0 dropped=0 restore=0 profile=shenzhou host=9 online=1'
expect tv-guard "$idle" tv4k shenzhou +60
expect tv-start-wait '等待主屏稳定 owned=0 created=0' tv4k coexist shenzhou +2
expect tv-start-companion "$tvComp9" tv4k coexist pair shenzhou +3 +3 keep
expect tv-companion-5994 "$tvComp9" tv4k host5994 coexist shenzhou +3 +3 keep
expect tv-companion-900 "$tvComp9Big" tv900 coexist shenzhou-900 +3 +3 keep
expect tv-companion-idempotent 'profile=shenzhou host=9 online=2' tv4k coexist shenzhou +3 +3 keep shenzhou toggle keep +60
expect tv-companion-stop "$gone" tv4k coexist shenzhou +3 stop +10
expect tv-companion-exit "$gone" tv4k coexist shenzhou +3 reopen +60
expect tv-companion-other '保持中 owned=32' tv4k coexist pair shenzhou +3 +3 keep huawei +4 keep
expect tv-companion-back 'profile=shenzhou host=9 online=2' tv4k coexist pair shenzhou +3 +3 keep huawei +4 keep shenzhou +3 +3 keep
for src in ipad ipad-900 huawei huawei-1064; do
    expect "tv-$src-early" "$waiting" tv4k coexist pair "$src" +1 keep shenzhou +2 keep toggle
    expect "tv-$src-companion" 'profile=shenzhou host=9 online=2' \
        tv4k coexist reverse pair "$src" +1 keep toggle shenzhou +3 +3 keep
    expect "tv-$src-900-wait" "$waiting" tv4k coexist pair "$src" +1 keep shenzhou-900 +2
    expect "tv-$src-900-trial" '待确认 owned=35 created=2 dropped=1 restore=0 profile=shenzhou-900' \
        tv4k coexist pair "$src" +1 keep shenzhou-900 +3 +3
done
expect tv-lag-then-stable "$waiting" tv4k coexist pair huawei +1 keep lag shenzhou +7 retired +2
expect tv-lag-ready '核验中 owned=34 created=2 dropped=1' tv4k coexist pair huawei +1 keep lag shenzhou +7 retired +3
expect tv-no-overlap "$gone" tv4k coexist pair huawei +1 keep lag shenzhou +10 retired +10
expect tv-cancel "$gone" tv4k coexist pair ipad +1 keep toggle shenzhou-900 +2 stop +60
expect tv-reopen "$gone" tv4k coexist pair ipad +1 keep toggle shenzhou-900 +2 reopen +60
expect tv-other-waits "$waiting" tv4k coexist pair ipad +1 keep huawei +2
expect tv-other-ready '待确认 owned=32 created=2 dropped=1' tv4k coexist pair ipad +1 keep huawei +4
expect tv-unconfirmed '待机 owned=0 created=2 dropped=2 restore=0' tv4k coexist pair ipad +1 keep toggle shenzhou-900 +3 +3 +49
expect tv-trial-only 'profile=shenzhou-900 host=9 online=2' tv4k coexist pair ipad +1 keep toggle shenzhou-900 +3 +3 keep toggle
expect tv-reconfirm '待确认 owned=34 created=2 dropped=1' tv4k coexist pair shenzhou-900 +3 +3 keep shenzhou +3 +3
expect tv-restore-matching '核验中 owned=34' physical coexist pair shenzhou +3 +3 keep toggle reopen tv4k +18
expect tv-restore-900 '核验中 owned=35' physical coexist pair shenzhou-900 +3 +3 keep toggle reopen tv4k +18
expect tv-restore-unchanged '保持中 owned=33 created=2 dropped=1 restore=1' tv4k coexist pair ipad +1 keep toggle reopen +16
expect tv-restore-disarm-fails '保持中 owned=33 created=1 dropped=0 restore=1' tv4k coexist pair ipad +1 keep toggle nosave shenzhou +60
for fault in host1x host30 hostzero host5994 tv900; do
    expect "tv-reset-$fault" "$waiting" tv4k coexist pair huawei +1 keep shenzhou +2 "$fault" +1 tv4k host60 +2
    expect "tv-unstable-$fault" "$gone" tv4k coexist pair huawei +1 keep shenzhou-900 +2 "$fault" +60
done
expect tv-restore-timing '核验中 owned=34' tv4k coexist pair huawei +1 keep shenzhou +2 host30 +1 host60 +3
expect tv-wrong-mode '未在 10 秒内恢复并稳定' tv4k coexist pair huawei +1 keep shenzhou +1 host1x +15 diagnostic
for fault in badscan empty replace newid extra hostmirror inactive; do
    expect "tv-wait-conflict-$fault" "$gone" tv4k coexist pair ipad +1 keep shenzhou-900 +2 "$fault" +60
done
for fault in badscan replace newid extra hostmirror inactive; do
    expect "tv-companion-conflict-$fault" "$gone" tv4k coexist shenzhou +3 +3 keep "$fault" +60
done
# empty removes the TV only: keep the Shenzhou virtual main display.
expect tv-companion-conflict-empty '保持中 owned=34 created=1 dropped=0 restore=0 profile=shenzhou host=0 online=1' tv4k coexist shenzhou +3 +3 keep empty +60
expect tv-wait-conflict-takeover "$gone" tv4k coexist pair ipad +1 keep shenzhou-900 +2 takeover +60
# takeover on the side TV is ignored once virtual-main layout matches.
expect tv-companion-conflict-takeover "$tvComp9" tv4k coexist shenzhou +3 +3 keep takeover +60
expect tv-companion-drift "$tvComp9" tv4k coexist shenzhou +3 +3 keep host30 host60 +60
expect tv-companion-reselect '核验中 owned=34' tv4k coexist shenzhou +1 huawei +2
expect tv-4k-30 "$idle" tv4k host30 coexist shenzhou +60
expect tv-4k-30-large "$idle" tv4k host30 coexist shenzhou-900 +60
expect tv-4k-no-rate "$idle" tv4k hostzero coexist shenzhou +60
# Non-Hisense 4K still uses DIRECT / mode path (no layout companion).
expect tv-other-direct "$directOther" other4k coexist shenzhou +3
expect tv-other-mode-start '未确认海信主屏或起始模式' other4k coexist shenzhou-900 +3
expect tv-mode-existing 'writes=0 undos=0 mode=0' tv900 coexist shenzhou-900 +3 +3 keep stop
expect tv-mode-cancel-before 'writes=0 undos=0 mode=0' tv4k coexist shenzhou-900 +2 stop +60
expect tv-mode-other-tv "$idle" other4k coexist shenzhou-900 +60
expect tv-mode-other-tv-write 'writes=0 undos=0 mode=0' other4k coexist shenzhou-900 +60
for dst in ipad ipad-900 huawei huawei-1064; do
    expect "tv-companion-before-$dst" 'writes=0 undos=0 mode=0' tv4k coexist shenzhou-900 +3 +3 keep "$dst" +2
    expect "tv-companion-after-$dst" "profile=$dst host=9 online=2" tv4k coexist pair shenzhou-900 +3 +3 keep "$dst" +4 keep
    expect "tv-companion-return-$dst" 'profile=shenzhou-900 host=9 online=2' \
        tv4k coexist pair shenzhou-900 +3 +3 keep "$dst" +4 keep shenzhou-900 +3 +3 keep
done
# v0.10.0: reproduce HISENSE #3 -> 1x placeholder #88 -> real HDMI.
tvDirect='直用主屏 owned=0 created=1 dropped=1 restore=0 profile=shenzhou host=3 online=1'
# After HDMI return, Shenzhou keeps the virtual main display; Hisense joins as side/mirror.
tvCompanion='保持中 owned=34 created=1 dropped=0 restore=0 profile=shenzhou host=3 online=2'
tvCompanionBig='保持中 owned=35 created=1 dropped=0 restore=0 profile=shenzhou-900 host=3 online=2'
autoStd='保持中 owned=34 created=1 dropped=0 restore=0 profile=shenzhou host=0 online=1'
autoBig='保持中 owned=35 created=1 dropped=0 restore=0 profile=shenzhou-900 host=0 online=1'
noAuto='等待无头接管 owned=0 created=0 dropped=0 restore=0'
# HDMI: create Shenzhou companion first, then unplug/replug around the virtual main.
sz='hisense hotplug coexist shenzhou +3 +3 keep'
sz900='hisense hotplug coexist shenzhou-900 +3 +3 keep'
expect hdmi-default 'hotplug=0 takeover=0' hisense coexist shenzhou +3 +3 keep unplug +90
expect hdmi-old-guard "$autoStd" hisense coexist shenzhou +3 +3 keep unplug +4
expect hdmi-idle "$idle" hotplug hisense unplug +90 hisense +12
expect hdmi-toggle-only "$idle" hisense hotplug coexist unplug +90
expect hdmi-pref-on 'hotplug=1 takeover=0' hotplug reopen +60
expect hdmi-pref-off 'hotplug=0 takeover=0' hotplug reopen hotplug reopen +60
expect hdmi-pref-error 'hotplug=0 takeover=0' nosave hotplug
expect hdmi-standby-after-reopen "$gone" hisense hotplug coexist shenzhou +3 reopen +90
expect hdmi-88 '海信已离线，继续使用神舟虚拟主屏' $sz unplug
expect hdmi-detach "$autoStd" $sz unplug +4
expect hdmi-detach-empty "$autoStd" $sz empty +4
expect hdmi-still-on "$autoStd" $sz unplug +900
expect hdmi-no-persist 'hotplug=1 takeover=0' $sz unplug +4 reopen +90
expect hdmi-reopen-idle "$gone" $sz unplug +4 reopen +90
expect hdmi-large "$autoBig" $sz900 unplug +4
expect hdmi-big-no-write 'writes=0 undos=0 mode=0' $sz900 unplug +4 hisense +3
expect hdmi-back-standard "$tvCompanionBig" $sz900 unplug +4 hisense +3
expect hdmi-big-natural "$autoBig" tv900 hotplug coexist shenzhou-900 +3 +3 keep unplug +4
expect hdmi-large-replug "$tvCompanion" $sz unplug +4 tv900 +3
expect hdmi-no-arming "$idle" hisense hotplug coexist shenzhou +2 unplug +60
expect hdmi-no-manual-retry "$gone" hisense hotplug coexist shenzhou +3 stop unplug +50
expect hdmi-stopped "$gone" $sz unplug +2 stop +60 hisense +5 unplug +30
expect hdmi-off-wait "$autoStd" hisense hotplug coexist shenzhou +3 +3 keep unplug +2 hotplug +50
expect hdmi-off-live-keeps "$autoStd" $sz unplug +4 hotplug +60
expect hdmi-off-live-guard "$gone" $sz unplug +4 hotplug hisense +12
expect hdmi-stop-wait-return "$gone" $sz unplug +4 hisense +1 stop +60
expect hdmi-rapid-return '待确认 owned=34' hisense hotplug coexist shenzhou +3 unplug +2 hisense +3
expect hdmi-bounce "$gone" hisense hotplug coexist shenzhou +3 unplug +2 hisense +1 unplug +2
expect hdmi-back-one "$tvCompanion" $sz unplug +4 hisense +3
expect hdmi-back-reordered "$tvCompanion" $sz unplug +4 reverse hisense +3
expect hdmi-back-mirror "$tvCompanion" $sz unplug +4 pair hisense +3
expect hdmi-replug-number 'profile=shenzhou host=9 online=2' $sz unplug +4 tv4k +3
expect hdmi-lag "$tvCompanion" $sz unplug +4 lag hisense +5
expect hdmi-lag-hold "$tvCompanion" $sz unplug +4 lag hisense +5 retired +2
expect hdmi-lag-release "$tvCompanion" $sz unplug +4 lag hisense +5 retired +3
expect hdmi-lag-stop "$tvCompanion" $sz unplug +4 lag hisense +10 retired +10
expect hdmi-resettle "$tvCompanion" $sz unplug +4 hisense host30 +2 host60 +3
expect hdmi-more "$tvCompanion" $sz unplug +4 hisense +3 unplug +4 hisense +3 unplug +4 hisense +3
expect hdmi-change-profile 'profile=shenzhou-900 host=3 online=2' $sz unplug +4 shenzhou-900 +1 keep hisense +3
expect hdmi-cold-start "$tvCompanion" unplug hotplug shenzhou +1 keep hisense +3
expect hdmi-headless-needs-keep "$gone" unplug hotplug shenzhou +1 hisense +10
expect hdmi-restore-off "$tvCompanion" unplug hotplug shenzhou +1 keep toggle hisense +3
expect hdmi-restore-failure '待机 owned=0 created=1 dropped=1 restore=1' unplug hotplug shenzhou +1 keep toggle nosave hisense +20
expect hdmi-shenzhou-mirror '已保留同屏' unplug hotplug layout-mirror shenzhou +1 keep hisense +3
expect hdmi-shenzhou-main '主屏  1920×1080' unplug hotplug shenzhou +1 keep hisense +3
expect hdmi-not-other "$directOther" other4k hotplug coexist shenzhou +3
expect hdmi-other-screen "$gone" $sz unplug +4 other4k +90
expect hdmi-change-serial "$gone" $sz unplug +4 replace hisense +30
expect hdmi-fail-once "$gone" hisense hotplug coexist fail shenzhou +3 +60
expect hdmi-direct-create "$tvCompanion" hisense coexist shenzhou +3 +3 keep
for event in host30 hostzero host1x takeover; do
    expect "hdmi-back-side-$event" "$tvCompanion" $sz unplug +4 hisense "$event" +60
done
for event in hostmirror inactive extra badscan replace; do
    expect "hdmi-back-abort-$event" "$gone" $sz unplug +4 hisense "$event" +60
done
# v0.11.0: Huawei #106 and iPad already exist when HISENSE #3 goes away.
# Keep the original object. Only a confirmed session can re-arm on TV return.
for device in ipad ipad-900 huawei huawei-1064; do
    did=$(expected_id "$device")
    same="owned=$did created=1 dropped=0 restore=0 profile=$device host=0 online=1"
    tv="直用海信 owned=0 created=1 dropped=1 restore=0 profile=$device host="
    expect "tablet-off-$device" "$gone" hisense coexist pair "$device" +1 keep unplug +90
    expect "tablet-off-back-$device" "$gone" unplug "$device" +1 keep hisense +30
    expect "tablet-off-trial-$device" "原主屏已离线" hisense coexist pair "$device" +1 unplug +4 diagnostic
    expect "tablet-check-$device" "待确认 $same" hisense hotplug coexist pair "$device" unplug +2
    expect "tablet-trial-$device" "待确认 $same" hisense hotplug coexist pair "$device" +1 unplug +3
    expect "tablet-label-$device" "保留当前虚拟屏" hisense hotplug coexist pair "$device" +15 unplug +2
    expect "tablet-trial-edge-$device" "待确认 $same" hisense hotplug coexist pair "$device" +43 unplug +2
    expect "tablet-trial-expiry-$device" "$gone" hisense hotplug coexist pair "$device" +43 unplug +3 keep
    expect "tablet-trial-keep-$device" "保持中 $same" hisense hotplug coexist pair "$device" +1 unplug +3 keep +90
    expect "tablet-live-$device" "保持中 $same" hisense hotplug coexist pair "$device" +1 keep unplug +90
    expect "tablet-empty-$device" "保持中 $same" hisense hotplug coexist pair "$device" +1 keep empty +90
    expect "tablet-extended-$device" "保持中 $same" hisense hotplug coexist "$device" +4 keep unplug +90
    expect "tablet-no-restore-$device" "保持中 $same" hisense hotplug coexist pair "$device" +1 keep toggle unplug +60
    expect "tablet-restore-error-$device" "待机 owned=0 created=1 dropped=1 restore=1" hisense hotplug coexist pair "$device" +1 keep toggle nosave unplug +60
    expect "tablet-return-$device" "${tv}3 online=1" hisense hotplug coexist pair "$device" +1 unplug +3 keep hisense +3
    expect "tablet-number-$device" "${tv}9 online=1" hisense hotplug coexist pair "$device" +1 keep unplug reverse tv4k +30
    expect "tablet-zero-writes-$device" "writes=0 undos=0 mode=0" hisense hotplug coexist pair "$device" +1 keep unplug +5 tv900 +20
    expect "tablet-replug-trial-$device" "$gone" hisense hotplug coexist pair "$device" +1 unplug +5 hisense +3 unplug +30
    expect "tablet-return-cold-$device" "${tv}3 online=1" unplug hotplug "$device" +1 keep hisense +30
    expect "tablet-return-cold-trial-$device" "$gone" unplug hotplug "$device" +1 hisense +30 unplug +60
    expect "tablet-stop-$device" "$gone" hisense hotplug coexist pair "$device" +1 keep unplug +2 stop hisense +4 unplug +20
    expect "tablet-disarmed-$device" "$gone" hisense hotplug coexist pair "$device" +1 keep unplug +1 hisense +3 hotplug unplug +20
    expect "tablet-rearm-$device" "保持中 owned=$did created=2 dropped=1 restore=0 profile=$device host=0 online=1" hisense hotplug coexist pair "$device" +1 keep unplug +2 hisense +3 unplug +4
    expect "tablet-cycle-$device" "直用海信 owned=0 created=3 dropped=3 restore=0 profile=$device host=3" unplug hotplug "$device" +1 keep hisense +3 unplug +4 hisense +3 unplug +4 hisense +3
    expect "tablet-reselect-$device" "待确认 owned=$did created=2 dropped=1 restore=0 profile=$device host=3 online=2" unplug hotplug "$device" +1 keep hisense +3 pair "$device" +1
    expect "tablet-no-stale-$device" "$gone" hisense hotplug coexist pair "$device" +1 keep unplug hisense +3 reopen unplug +60
done
for fault in wrong slow zero; do
    expect "tablet-mode-$fault" "$gone" hisense hotplug coexist pair huawei +1 keep "$fault" unplug +9
    expect "tablet-transient-$fault" "$live profile=huawei host=0 online=1" hisense hotplug coexist pair huawei +1 keep "$fault" unplug +2 ok +5
done
# Extend layout: a lone virtual mirror flag is a hard stop (no longer cleared by systemPair).
expect tablet-mode-mirror "$gone" hisense hotplug coexist pair huawei +1 keep mirror unplug +9
expect tablet-transient-mirror "$gone" hisense hotplug coexist pair huawei +1 keep mirror unplug +2 ok +5
# Hisense layout requests: default extend undoes OS pair once; layout-mirror keeps 同屏.
expect layout-extend-from-pair '已保留扩展屏' hisense coexist pair huawei +1 keep
expect layout-extend-count 'layouts=1 undolayouts=1' hisense coexist pair huawei +1 keep stop
expect layout-already-extend 'layouts=0 undolayouts=0 wantMirror=0' hisense coexist huawei +1 keep stop
# Leaving Shenzhou virtual-main extend must undo before a tablet profile; stay extend (not mirror).
expect layout-shenzhou-to-huawei 'wantMirror=0' hisense coexist shenzhou +3 +3 keep huawei +4 keep
expect layout-shenzhou-to-huawei-extend '已保留扩展屏' hisense coexist shenzhou +3 +3 keep huawei +4 keep
expect layout-shenzhou-to-ipad '已保留扩展屏' hisense coexist shenzhou +3 +3 keep ipad +4 keep
expect layout-shenzhou-to-huawei-undo 'undolayouts=1' hisense coexist shenzhou +3 +3 keep huawei +1
# Changing layout while LIVE must re-request once, not just flip wantMirror and fail.
expect layout-live-to-mirror '已保留同屏' hisense coexist shenzhou +3 +3 keep layout-mirror +3 keep
expect layout-live-back-extend '已保留扩展屏' hisense coexist shenzhou +3 +3 keep layout-mirror +3 keep layout-extend +3 keep
expect layout-mirror-keep '已保留同屏' hisense coexist layout-mirror pair huawei +1 keep
expect layout-mirror-count 'layouts=0 undolayouts=0 wantMirror=1 layout=0' hisense coexist layout-mirror pair huawei +1 keep
expect layout-request-mirror 'layouts=1 undolayouts=0 wantMirror=1 layout=1' hisense coexist layout-mirror huawei +1
expect layout-fail "$gone" hisense coexist layoutfail pair huawei +1
expect layout-fail-diag '模拟系统拒绝同屏或扩展布局' hisense coexist layoutfail pair huawei +1 diagnostic
expect layout-fail-no-write 'layouts=0 undolayouts=0' hisense coexist layoutfail pair huawei +1
expect layout-retry-manual 'layouts=1 undolayouts=1' hisense coexist layoutfail pair huawei +1 ok hisense pair huawei +1 keep stop
# Startup restore & live layout-mirror regressions on Hisense.
expect layout-restore-shenzhou-main 'restore=1 profile=shenzhou host=3 online=2 | 已保留扩展屏（虚拟主屏，海信为副屏） | #34 主屏' \
    hisense coexist shenzhou +4 keep toggle reopen +19
expect layout-restore-shenzhou-900-main 'restore=1 profile=shenzhou-900 host=3 online=2 | 已保留扩展屏（虚拟主屏，海信为副屏） | #35 主屏' \
    hisense coexist shenzhou-900 +4 keep toggle reopen +19
expect layout-restore-mirror-huawei 'restore=1 profile=huawei host=3 online=2 | 已保留同屏' \
    hisense coexist layout-mirror huawei +1 keep toggle reopen +16
expect layout-restore-mirror-flag 'wantMirror=1' \
    hisense coexist layout-mirror huawei +1 keep toggle reopen +16
expect layout-restore-mirror-shenzhou 'restore=1 profile=shenzhou host=3 online=2 | 已保留同屏' \
    hisense coexist layout-mirror shenzhou +4 keep toggle reopen +19
expect layout-restore-mirror-shenzhou-flag 'wantMirror=1' \
    hisense coexist layout-mirror shenzhou +4 keep toggle reopen +19
expect layout-restore-extend-from-pair 'restore=1 profile=huawei host=3 online=2 | 已保留扩展屏' \
    hisense coexist huawei +1 keep toggle reopen hisense pair +16
expect layout-restore-extend-from-pair-count 'layouts=1 undolayouts=0 wantMirror=0 layout=1' \
    hisense coexist huawei +1 keep toggle reopen hisense pair +16
expect layout-live-mirror-trial-disarms '待确认 owned=32 created=1 dropped=0 restore=0' \
    hisense coexist huawei +1 keep toggle layout-mirror
expect layout-live-mirror-keep-rearms '保持中 owned=32 created=1 dropped=0 restore=1 profile=huawei host=3 online=2 | 已保留同屏' \
    hisense coexist huawei +1 keep toggle layout-mirror keep
expect layout-live-mirror-reopen 'restore=1 profile=huawei host=3 online=2 | 已保留同屏' \
    hisense coexist huawei +1 keep toggle layout-mirror keep reopen +16
expect layout-live-mirror-reopen-flag 'wantMirror=1' \
    hisense coexist huawei +1 keep toggle layout-mirror keep reopen +16
expect layout-live-mirror-timeout "$gone" \
    hisense coexist huawei +1 keep toggle layout-mirror +46
expect layout-live-mirror-unconfirmed-reopen "$gone" \
    hisense coexist huawei +1 keep toggle layout-mirror reopen +60
expect layout-live-mirror-nosave '保持中 owned=32 created=1 dropped=0 restore=1' \
    hisense coexist huawei +1 keep toggle nosave layout-mirror
expect layout-live-mirror-nosave-extend 'restore=1 profile=huawei host=3 online=2 | 已保留扩展屏' \
    hisense coexist huawei +1 keep toggle nosave layout-mirror +1
expect layout-live-mirror-nosave-flag 'layouts=0 undolayouts=0 wantMirror=0' \
    hisense coexist huawei +1 keep toggle nosave layout-mirror +1
expect layout-trial-expired-click "$gone" \
    hisense coexist huawei +46 layout-mirror
expect layout-tv-only-mirror-shenzhou '保持中 owned=34 created=2 dropped=1 restore=0 profile=shenzhou host=3 online=2 | 已保留同屏' \
    unplug hotplug huawei +1 keep hisense +3 layout-mirror shenzhou +4 keep
expect layout-help-hotplug-shenzhou '保持中 owned=34' \
    hisense hotplug coexist shenzhou +4 keep unplug +4 hisense +3
# Layout switch after automatic startup restore reaches LIVE.
expect layout-auto-restore-to-mirror 'restore=1 profile=huawei host=3 online=2 | 已保留同屏' \
    hisense coexist huawei +1 keep toggle reopen +16 layout-mirror +1 keep
expect layout-auto-restore-to-mirror-flag 'wantMirror=1' \
    hisense coexist huawei +1 keep toggle reopen +16 layout-mirror +1 keep
expect layout-auto-restore-to-extend 'restore=1 profile=huawei host=3 online=2 | 已保留扩展屏' \
    hisense coexist layout-mirror huawei +1 keep toggle reopen +16 layout-extend +1 keep
expect layout-auto-restore-to-extend-flag 'wantMirror=0' \
    hisense coexist layout-mirror huawei +1 keep toggle reopen +16 layout-extend +1 keep
expect layout-auto-restore-shenzhou-to-mirror 'restore=1 profile=shenzhou host=3 online=2 | 已保留同屏' \
    hisense coexist shenzhou +4 keep toggle reopen +19 layout-mirror +1 keep
# Headless/unplugged Shenzhou-900 reconnects to OS-mirrored Hisense, then switches to Huawei.
expect hdmi-cold-900-pair-to-huawei '保持中 owned=32' \
    unplug hotplug shenzhou-900 +1 keep pair hisense +3 huawei +4 keep
expect hdmi-unplug-900-pair-to-huawei '保持中 owned=32' \
    hisense hotplug coexist shenzhou +4 keep unplug +4 shenzhou-900 +1 keep pair hisense +3 huawei +4 keep
expect hdmi-cold-mirror-900-pair-to-huawei '保持中 owned=32 created=2 dropped=1 restore=0 profile=huawei host=3 online=2 | 已保留同屏' \
    unplug hotplug layout-mirror shenzhou-900 +1 keep pair hisense +3 huawei +4 keep
for fault in extra badscan other4k replace; do
    expect "tablet-back-abort-$fault" "$gone" hisense hotplug coexist pair huawei +1 keep unplug +2 "$fault" +15 hisense +30
done
expect tablet-unknown-tv "$gone" other4k hotplug coexist pair huawei +1 keep unplug +60
expect tablet-no-mismatch "$gone" hisense hotplug coexist pair huawei +1 keep unplug +2 replace hisense +20
expect tablet-foreign "$gone" hisense hotplug coexist pair huawei +1 keep unplug +2 other4k +20
expect tablet-bad-mode "$gone" hisense hotplug coexist pair huawei +1 keep unplug +2 zero +1 hisense hostzero +20
expect tablet-bad-return "$gone" hisense hotplug coexist pair huawei +1 keep unplug +2 hisense inactive +20
expect tablet-identity "待机 owned=0 created=2 dropped=2 restore=0" hisense hotplug coexist pair huawei +1 keep unplug +2 ipad +1 keep replace hisense +30
expect tablet-lag "等待海信接管 owned=0 created=1 dropped=1" hisense hotplug coexist pair huawei +1 keep unplug +3 lag hisense +5
expect tablet-retired "直用海信 owned=0 created=1 dropped=1" hisense hotplug coexist pair huawei +1 keep unplug +3 lag hisense +5 retired +3
expect tablet-lag-abort "$gone" hisense hotplug coexist pair huawei +1 keep unplug +3 lag hisense +11 retired +3 unplug +50
expect tablet-change "直用海信 owned=0 created=2 dropped=2 restore=0 profile=ipad host=3" hisense hotplug coexist pair huawei +1 keep unplug +3 ipad +1 keep hisense +3
expect tablet-switch '核验中 owned=34 created=2 dropped=1 restore=0 profile=shenzhou host=3' hisense hotplug coexist pair huawei +1 keep unplug +3 hisense +3 shenzhou +3
expect tablet-switch-large "直用海信 owned=0 created=1 dropped=1 restore=0 profile=huawei host=3" hisense hotplug coexist pair huawei +1 keep unplug +3 tv900 +3
expect tablet-switch-large-size "1600×900  /  3200×1800 px" hisense hotplug coexist pair huawei +1 keep unplug +3 tv900 +3
expect tablet-switch-native "1920×1080  /  1920×1080 px" hisense hotplug coexist pair huawei +1 keep unplug +3 hisense host1x +4
expect tablet-bounce "直用海信 owned=0 created=1 dropped=1 restore=0 profile=ipad host=3" unplug hotplug ipad +1 keep hisense +3 unplug +2 hisense +3
expect tablet-cancel-handoff "$gone" unplug hotplug ipad +1 keep hisense +3 unplug +2 stop +30
expect tablet-no-retry "待机 owned=0 created=2 dropped=2 restore=0" unplug hotplug ipad +1 keep hisense +3 fail unplug +90
expect tablet-restore-disabled "$gone" hisense hotplug coexist pair huawei +1 keep toggle unplug +2 reopen +120
expect tablet-no-login-bypass "待机 owned=0 created=2 dropped=2 restore=0" hisense hotplug coexist pair ipad +1 keep toggle reopen +15 unplug +60
if "$bin" --simulate typo >/dev/null 2>&1; then exit 1; fi
printf 'PASS invalid input\n%d scenarios passed (simulation only)\n' "$((count+1))"

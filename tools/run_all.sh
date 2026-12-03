#!/usr/bin/env bash
# Run every local check; exit non-zero if anything fails.
# Used locally and by .github/workflows/release.yml before packaging.
set -uo pipefail
cd "$(dirname "$0")/.."
fail=0
check() { # name, command, expected text (optional)
	local name="$1" cmd="$2" want="${3:-}" out
	out=$(eval "$cmd" 2>&1); local rc=$?
	if [ $rc -ne 0 ] || grep -qE "^lua5\.1:|FAIL|problems$" <<<"$out" || { [ -n "$want" ] && ! grep -qF -- "$want" <<<"$out"; }; then
		echo "FAIL  $name"; echo "$out" | tail -15 | sed 's/^/      /'; fail=1
	else
		echo "ok    $name"
	fi
}

for f in Modules/*.lua Locales/*.lua; do check "syntax $f" "luac5.1 -p '$f' && rm -f luac.out"; done
check "harness enUS" "lua5.1 tools/harness.lua . enUS" "HARNESS OK"
check "harness ruRU" "lua5.1 tools/harness.lua . ruRU" "HARNESS OK"
keys=$(mktemp)
grep -h -o 'L\["[^"]*"\]' Modules/*.lua | sed -E 's/^L\["(.*)"\]$/\1/' | sort -u > "$keys"
check "locales" "lua5.1 tools/loccheck2.lua . '$keys'" "all OK"
rm -f "$keys"
check "learned priority" "lua5.1 tools/learn_test.lua . | awk -F'\t' '/^learned:/{l=\$2} /^taste:/{t=\$2} END{print (l==t ? \"order ok\" : \"order differs\")}'" "order ok"
check "situational spells" "lua5.1 tools/situational_test.lua ." "Exorcism kept 4th:	true"
check "auto adapt" "lua5.1 tools/autoadapt_test.lua ." "swaps A B C"
check "decay" "lua5.1 tools/decay_test.lua ." "50.0"
check "priority list" "lua5.1 tools/list_test.lua ." "add Holy Shield"
check "range" "lua5.1 tools/range_test.lua ." "Exorcism      InRange=false expected=false OK"
check "mana" "lua5.1 tools/mana_test.lua . | grep -E 'cost 400 > mana 300 +-> false'"
check "restricted auras" "lua5.1 tools/restrict_test.lua ." "api throws:"
check "grid snapping" "lua5.1 tools/snap_test.lua ." "dx 40.0, dy -200.0"
check "loading screens" "lua5.1 tools/loading_test.lua . enUS" "LOADING TEST DONE"
check "auto food/bag" "lua5.1 tools/autoslot_test.lua . enUS" "AUTOSLOT TEST DONE"
check "max level: food and bag off" "lua5.1 tools/autoslot_test.lua . enUS" "level 60, food + bag:        foodOn=false bagOn=false"
check "max level: hand switch kept" "lua5.1 tools/autoslot_test.lua . enUS" "level 60, bag on by hand:    foodOn=false bagOn=true"
check "level up to max switches off" "lua5.1 tools/autoslot_test.lua . enUS" "level up 59 -> 60:           foodOn=false bagOn=false"
check "food: XP food by smallest count" "lua5.1 tools/food_test.lua . enUS" "pick, level 60:	12210x3"
check "food: XP food by level" "lua5.1 tools/food_test.lua . enUS" "pick, level 10:	2683x15"
check "food: new food waits until loaded" "lua5.1 tools/food_test.lua . enUS" "unloaded new food not picked:	12210x3"
check "food: new food by eating spell" "lua5.1 tools/food_test.lua . enUS" "loaded new food picked:	999001x2"
check "food: new food level check" "lua5.1 tools/food_test.lua . enUS" "new food above level skipped:	12210x3"
check "food: stat Well Fed not counted" "lua5.1 tools/food_test.lua . enUS" "stat Well Fed counts:	false"
check "food: XP Well Fed counted" "lua5.1 tools/food_test.lua . enUS" "XP Well Fed counts:	true"
check "food: no chat line on death" "lua5.1 tools/food_test.lua . enUS" "death -> chat lines:	0"
check "food: chat line on a normal fade" "lua5.1 tools/food_test.lua . enUS" "normal fade -> chat lines:	1"
check "food: count in the corner" "lua5.1 tools/food_test.lua . enUS" "food count:	2"
check "food: bag uses the game cooldown" "lua5.1 tools/food_test.lua . enUS" "bag cooldown:	990	60	bag count:	[]"
check "food: camp kit count in the corner" "lua5.1 tools/food_test.lua . enUS" "camp count:	2	camp cooldown:	0"
check "food: nothing under item icons" "lua5.1 tools/food_test.lua . enUS" "text under items:	[]"
check "food: no garbage" "lua5.1 tools/food_test.lua . enUS" "garbage per pick: 0.00 KB, per text update: 0.00 KB"
check "food: bag burst throttled" "lua5.1 tools/food_test.lua . enUS" "bag burst -> checks scheduled:	1"
check "food: next bag change checked" "lua5.1 tools/food_test.lua . enUS" "next change after the check -> scheduled again:	2"
check "hand-over" "lua5.1 tools/handover_test.lua . enUS" "HANDOVER TEST DONE"
check "seal" "lua5.1 tools/seal_test.lua . enUS" "SEAL TEST DONE"
check "chat links" "lua5.1 tools/links_test.lua . enUS" "LINKS TEST DONE"
check "idle / pre-pull" "lua5.1 tools/idle_prepull_test.lua . enUS" "IDLE PREPULL TEST DONE"
check "stored by spell ID" "lua5.1 tools/storage_test.lua . enUS" "loaded wins:	Правосудие	->	Щит небес	12.5"
check "talents forget cooldowns, login ignored" "lua5.1 tools/talent_test.lua . enUS" "at login:	8"
check "talent change clears learned" "lua5.1 tools/talent_test.lua . enUS" "after respec:	nil"
check "cooldowns asked only after events" "lua5.1 tools/talent_test.lua . enUS" "queries in 10 s without events:	5"
check "sticky order: close pair stays" "lua5.1 tools/sticky_test.lua . enUS" "close pair stays:	true"
check "sticky order: borderline stays" "lua5.1 tools/sticky_test.lua . enUS" "borderline stays:	true"
check "sticky order: clear habit swaps" "lua5.1 tools/sticky_test.lua . enUS" "clear habit swaps:	true"
check "sticky order: no flip back" "lua5.1 tools/sticky_test.lua . enUS" "no flip back:	true"
check "sticky order: waits for 100" "lua5.1 tools/sticky_test.lua . enUS" "waits for 100:	true"
check "new spells: first run quiet" "lua5.1 tools/newspell_test.lua . enUS" "first run quiet:	true"
check "new spells: new spell joins at the end" "lua5.1 tools/newspell_test.lua . enUS" "new spell on timeline:	true	at the end:	true"
check "new spells: control spell left alone" "lua5.1 tools/newspell_test.lua . enUS" "control spell left alone:	true"
check "new spells: unlearned spell gone" "lua5.1 tools/newspell_test.lua . enUS" "unlearned gone:	true"
check "new spells: relearned back quietly" "lua5.1 tools/newspell_test.lua . enUS" "relearned back quietly:	true"
check "new spells: removed by hand stays removed" "lua5.1 tools/newspell_test.lua . enUS" "removed by hand stays removed:	true"
check "new spells: seen spells saved by ID" "lua5.1 tools/newspell_test.lua . enUS" "saved by ID:	true"
check "new spells: seen spells loaded by name" "lua5.1 tools/newspell_test.lua . enUS" "loaded by name:	true"
check "priority: one line per swap" "lua5.1 tools/swaplines_test.lua . enUS" "lines:	2"
check "priority: off hint on the last line" "lua5.1 tools/swaplines_test.lua . enUS" "hint only on last:	true"
check "priority: off hint once per login" "lua5.1 tools/swaplines_test.lua . enUS" "second adjustment without hint:	true"
check "cooldown from tooltip (sec)" "lua5.1 tools/tipcd_test.lua . enUS" "en sec:	8"
check "cooldown from tooltip (min)" "lua5.1 tools/tipcd_test.lua . enUS" "en min:	3600"
check "cooldown from tooltip (decimal)" "lua5.1 tools/tipcd_test.lua . enUS" "en decimal:	1.5"

[ $fail -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit $fail

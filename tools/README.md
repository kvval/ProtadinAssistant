# Test tools (no game needed)

Run from the repository root (it is the addon folder): `cd /mnt/d/VC/paladon`

- `luac5.1 -p *.lua` - syntax
- `lua5.1 tools/harness.lua . enUS` (or `ruRU`) - whole addon on a mocked WoW API, must end with `HARNESS OK`
- locale check:
  `grep -h -o 'L\["[^"]*"\]' Modules/*.lua | sed -E 's/^L\["(.*)"\]$/\1/' | sort -u > /tmp/used_keys.txt && lua5.1 tools/loccheck2.lua . /tmp/used_keys.txt`
- model tests: `learn_test.lua`, `notice_test.lua`, `loading_test.lua` (needs harness env, run like harness), `food_test.lua` (same), `snap_test.lua`, `list_test.lua`, `range_test.lua`, `restrict_test.lua` - each takes the addon dir as the first argument.

- `tools/install.sh` - copy the addon files into the game's AddOns folder (set `WOW_ADDONS` to override the path)
- `run_all.sh` - every check above in one go; must end with "ALL CHECKS PASSED" (CI runs it before packaging).
- `food_test.lua` - XP food pick (level, smallest count, new food by eating spell), XP Well Fed only, item slot texts, no garbage, bag-change throttle, no chat line on death.
- `xp_food_from_game.py` - builds the XP food tables from WoW Forever's game data on wago.tools (`python3 -I tools/xp_food_from_game.py [build]`).

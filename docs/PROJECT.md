# Protadin Assistant - project notes

Addon for Protection Paladins in **World of Warcraft: Forever**. Author on CurseForge: Lori Quaid. License: MIT.
Current version: **1.1.0**, published on CurseForge and GitHub Releases on 2026-12-03 (all releases since 1.0.3 go through GitHub Actions).

Links: [CurseForge](https://www.curseforge.com/wow/addons/protadin-assistant) (project 1826638) · [GitHub](https://github.com/kvval/ProtadinAssistant)

## Where things are

| What | Where |
|---|---|
| Source code | `/mnt/d/VC/paladon/` - git repo, the root is the addon: `ProtadinAssistant.toc`, `Modules/`, `Locales/`, `Libs/` |
| Installed copy (game) | `C:\WarCraft\World of Warcraft\_forever_\Interface\AddOns\ProtadinAssistant\` - a copy, not a link; run `tools/install.sh` after every change |
| Release zips | built by GitHub Actions on a tag; `dist/` holds old local builds only (not in git) |
| CurseForge page text | `docs/curseforge-description.md` - first line is a comment with the Summary; pasted by hand, the packager doesn't update it |
| Changelog for CurseForge | `CHANGELOG.md` - cumulative, newest version on top (used by the packager) |
| In-game Lua errors | `_forever_\Logs\General.log`, lines with `[E][Lua]` (written on exit / reload) |
| Saved settings | `_forever_\WTF\Account\<ACCOUNT>\SavedVariables\ProtadinAssistant.lua` |

Test character: Lori-Quaid (Protection paladin, English client).

## The client (WoW Forever)

- Official Blizzard product `wowf`, client 1.60.1, **Interface 16001**.
- Classic-like 1.x gameplay on the modern **Midnight (12.x) engine**: C_Spell, C_UnitAuras, Settings API, secret values.
- Forever-specific content: own dungeons, Seal of Fury, Swift Judgement, Holy Strike as a rotation spell, camping (Basic Campfire Kit, Camp Benefits), Cozy Sleeping Bag (Well-Rested), cooked food gives Well Fed with +5% kill XP for 15 min.
- On Forever, Judgement does **not** consume the seal; a seal lasts 30 s.

### Engine quirks we hit (important for any change)

1. **Cooldowns are secret in combat.** `C_Spell.GetSpellCooldown` returns secret values. Cast events (`UNIT_SPELLCAST_SUCCEEDED`) are readable, so the addon times cooldowns itself and learns real durations out of combat.
2. **Auras in instances:** `C_UnitAuras.GetAuraDataByIndex` throws an error ("Auras cannot be accessed when secret while tainted"). Check `C_Secrets.ShouldAurasBeSecret()` first and wrap the call in `pcall`. Drops can still be seen via `UNIT_AURA` `removedAuraInstanceIDs`.
3. **Loading screens and login / reload:** the client briefly reports empty buff and tracking lists. The buff module ignores scans while loading and for 3 s after entering the world.
4. **Target checks:** `C_Spell.IsSpellUsable` says "usable" for Exorcism on a beast. `C_Spell.IsSpellInRange` returns `nil` both for an invalid target and for spells without range. Rule: `nil` plus a spell that has range means an invalid target.
5. **Lua gotcha:** `tostring(f())` errors when `f` returns nothing - wrap it as `tostring((f()))`.

## What the addon does (1.0.6)

**Buff tracker** (secure, clickable buttons): Aura, Blessing (own only), Righteous Fury, Tracking, Well Fed, Well-Rested, Camp Benefits.
- A fade or the wrong buff makes the icon blink red and puts one chat line ("X has faded" / "X is up, expected Y").
- A click recasts the buff, eats the XP food with the smallest count in the bags, or uses the sleeping bag / campfire kit.
- On first run it takes the aura, blessing and tracking already active.
- Well Fed / Well-Rested are switched on or off at every login by what's in the bags, unless the player switched them by hand. Camp Benefits is always shown.
- Default place: right side, under the minimap. Hidden while dead, on a flight path or in a vehicle.
- Pre-pull check: on a ready check or entering a dungeon, one chat line "Missing: ..." (Aura, Blessing, Righteous Fury, Food).
- Camp Benefits spell ID is learned when the buff is seen (`buffs.campBenefitsId`), so the camp icon works in any language after that.

**Cooldown timeline:** a 10 s track, countdowns, ready spells pop and hide, overlapping icons turn translucent. The **seal** is an entry of the rotation list ("Seal", internal key `__seal`, first by default): while a seal is up it travels the track with its time left; with no seal up it counts as "ready" and takes part in Suggest next and learning like any spell. (Until 1.0.3 it was a separate checkbox with a blinking icon at "now".) New installs see it always; "Only during combat" is an option (the welcome message points to it).
- **Suggest next:** gold icon, 132% size, pulsing glow = first ready, usable (incl. enough mana), in-range spell by priority; for the seal it shows the most used seal. A spell arriving at "now" turns into it seamlessly (no pop).
- **Highlight upcoming:** spells ready within 1.5 s grow smoothly to the "Suggest next" size, the border fades to gold.
- **Rotation, by prio:** one list of numbered drop-downs (position = priority; "- none -" removes a spell; "+ add a spell" adds one).
- **Which spells can be on the timeline** (`T:BuildCandidates`): from the current spellbook, not passive, not a buff (seals, blessings, auras, Righteous Fury are tracked elsewhere), base cooldown 2-60 s, plus the "Seal" entry. On by default: Judgement, Holy Strike, Consecration, Holy Shield, Exorcism and Seal; others are offered under "+ add a spell". Since 1.0.9 spells learned later are added by themselves (see History).
- **Cooldown durations:** out of combat read from the client (on events); in combat from our timers started by casts, duration = tooltip ("8 sec cooldown", talents and gear counted in) → learned → base. Checked 2026-11-29: the Shieldsworn talent (Holy Strike 10 → 6 s) showed up as `tip=6 cd=6` with nothing to do.

**Priority from your play:** records pairwise choices (cast A while B was also ready). After 20 choices it offers an order (Apply / Forget). Details: casts that just follow the "Suggest next" hint are not learned (else the order confirms itself); every new choice ages old ones (half-life 500 choices); a pair counts only with ≥5 weighted comparisons and a winner whose Wilson lower bound (90%) is above 50%, so a few lucky casts (e.g. Exorcism 6:4) can't decide the order. Situational spells - castable in under half of the moments they are off cooldown (≥10 weighted observations, `learn.avail`), e.g. Exorcism, Hammer of Wrath - are left out of learning and keep the place the player gave them; shown in [brackets] in the suggested order. "Adapt automatically" (default on): after a fight, once 25 new choices are in, the learned order is applied and one chat line lists only the swaps ("priority Holy Shield <-> Judgement."). The old once-a-day "suggests a new priority" notice is gone. The first adjustment after each login ends with "Turn it off in [Options]" (clickable `addon:ProtadinAssistant:options` link).

**Other:**
- Minimap button (embedded LibDBIcon): LMB applies the learned priority, RMB opens options, Shift+LMB locks / unlocks, Shift+RMB resets positions, Ctrl+RMB opens debug.
- Options panel with three bordered sections: General, Buff tracker, Cooldown timeline.
- Frames are locked by default. While they are unlocked, an 8 px grid is shown and frames snap to it and to the screen centre.
- Multilingual: spells by ID (`Modules/Data.lua`), the interface in 10 languages (`Locales/Locales.lua`, key = English text).
- Slash commands: `/protadin` (`/pda`) `lock | unlock | reset | forget | debug | help`. `debug` opens a copyable window (Ctrl+A, Ctrl+C) and also lists the buffs on you; `auras` is an old alias.
- Chat messages show spells as clickable links (`ns.SpellLink`).
- One-time welcome message on the very first login.

## Saved data

In memory the addon uses spell names (client language). On disk (`ProtadinAssistantDB`, `storeVersion = 2`) everything spell-related is keyed by spell ID of rank 1: priority list, enabled spells, learned cooldowns, learning data (wins, avail, seals) and the chosen aura / blessing / tracking. `ns.LoadStored` converts IDs to names at login, `ns.SaveStored` back at logout (`PLAYER_LOGOUT`). Learned data survives a client language change. Non-paladin logins don't convert, so they leave the data untouched. Old name-keyed data (before 1.0.6) is converted on the first logout.

## Game data (WoW Forever tables)

The client's DB2 tables for Forever (product `wowf`) are on wago.tools as CSV: `https://wago.tools/db2/<Table>/csv?build=1.60.1.71139` (builds: `https://wago.tools/api/builds`, key `wowf`). Useful tables: SpellName, SpellEffect (EffectTriggerSpell, EffectAura), ItemSparse (Display_lang, RequiredLevel), ItemEffect + ItemXItemEffect (item -> use spell). Use them for any spell / item fact instead of guides or hand-made lists (Wowhead blocks scripts with 403).
- `tools/xp_food_from_game.py [build]` prints `XP_FOOD` / `XP_WELL_FED` for `Modules/Data.lua`; rerun after a Forever patch.
- Facts found there (build 71139): XP food is eaten with spells named "Nutritious Food" (47) / "Nutritious Drink" (13); they are the only spells that apply the 15 XP Well Fed buffs; 115 items use them (3 unnamed); required levels 1-55.

## Code layout

| File | Role |
|---|---|
| `Libs/` | LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0 (copied from DBM-Core / Masque) |
| `Locales/Locales.lua` | UI strings, `KEYS` list plus one table per locale |
| `Modules/Core.lua` | defaults, SavedVariables, helpers (spellbook, auras, cooldowns, range), movers, grid, slash commands |
| `Modules/Data.lua` | spell / item IDs, localized names, classifiers, XP food detection |
| `Modules/Buffs.lua` | buff tracker |
| `Modules/Timeline.lua` | timeline, suggest next, learned priority |
| `Modules/Options.lua` | options panel |
| `Modules/Minimap.lua` | minimap button |

## How we check changes (no game access from here)

1. `luac5.1 -p Modules/*.lua Locales/*.lua` checks the syntax. `luac5.1 -p -l` lists globals and catches accidental `SETGLOBAL`.
2. A mock WoW harness (`tools/harness.lua`, see `tools/README.md`) loads the whole addon in `.toc` order and runs the options, timeline, buffs and minimap clicks.
3. A locale check confirms that every `L[...]` used in the code is in `KEYS` and that every locale has all keys with matching `%s` / `%d`.
4. Targeted model tests in `tools/` (priority list, learning, decay, situational spells, auto-adapt, seal, hand-over, links, mana, range, loading screens, food, idle/pre-pull, storage by ID, grid).
5. Then `tools/install.sh` puts it into the game for an in-game check.
6. Performance: anything that runs every frame or on frequent events must not create tables (client API answers like `GetSpellCooldown`, `GetSpellPowerCost`, aura data are new tables each call). Check in game with `/protadin mem` (memory growth over 10 s plus garbage per function); targets: ~0 KB/s out of combat, under ~10 KB/s in combat. The mock harness can't measure this: its own method stubs allocate.

## History (short)

- **0.1-0.2:** buff tracker plus timeline. In-game test showed cooldowns are secret in combat, so own timers were added.
- **0.3:** multilingual by spell IDs; fix for aura errors in dungeons.
- **0.4:** Suggest next, Highlight upcoming, priority list (arrows, then drop-downs, then one merged list); Exorcism / target-type fix.
- **0.5:** options panel redesign (stacked bordered sections, newcomer-friendly labels, "Only during combat").
- **0.6:** priority learned from play, daily chat notice and its toggle; loading-screen false alarms fixed.
- **0.7:** clickable XP food, chat messages reworded, grid snapping, frames locked by default.
- **0.8:** minimap button (LibDBIcon).
- **1.0.0:** release. CurseForge page rewritten in the author's voice.
- **1.0.1:** upcoming spells grow smoothly (0-1.5 s, up to 120%) with a border fading to gold; "Suggest next" icon is 20% bigger with a pulsing gold glow; the ready pop matches the grown size.
- **1.0.2:** first-run experience: buff tracker defaults to the right side under the minimap; Well Fed / Well-Rested are switched on or off at every login depending on XP food / sleeping bag in the bags; timeline shown always for new installs; one-time welcome + tip about "Only during combat".
- **1.0.3:** a Well Fed / Well-Rested slot switched by hand in the options is never switched automatically again (foodManual / bagManual). Camp Benefits stays always visible (other players' campfires count too). First release built and uploaded by GitHub Actions.
- **1.0.4:** repository tidied up - code in `Modules/` and `Locales/`, notes in `docs/`. Learned priority: hint-following casts ignored, half-life 500 choices, Wilson confidence threshold (Exorcism no longer jumps to the top on a handful of casts). Situational spells detected automatically and kept in place. "Adapt automatically" replaces the daily notice. Seal became a normal rotation entry (no separate blinking icon, "Track Seal" option removed). Seal popularity: every seal cast is counted (half-life 100 casts, `learn.seals`); Suggest next shows the most used seal's icon; the options show "Seals you use: … %". Chat messages show spells as clickable links (`ns.SpellLink`). Mana check for Suggest next; Suggest next icon 132%; seamless hand-over. Published by accident in one bundled command (see agreements).
- **1.0.5:** option renamed "Chat message when a buff fades"; changelog made cumulative.
- **1.0.6:** pre-pull check, buff row hides when dead / taxi / vehicle, `/protadin help`, `/protadin forget`, copyable debug window (auras merged into debug, minimap Ctrl+LMB removed), Camp Benefits ID learned, first auto-adapt per login links to the options, saved data keyed by spell ID.

- **1.0.7:** much less garbage (the timeline asked the client about every cooldown, mana cost and range on every frame: ~60 KB/s out of combat, now ~0; in combat ~7 KB/s). Cooldowns are asked only on events, mana cost and range cached, UNIT_AURA updates filtered to our auras, no cooldown queries in combat after the first secret answer. Cooldown durations from the spell tooltip (SPELL_RECAST_TIME_* patterns; talents and gear counted in), talent change wipes learned durations. Camp Benefits ID 1229741 built in. `/protadin mem` (not in help): memory growth over 10 s with garbage per function.

- **1.0.8:** learned order sticks - a pair swaps only when the lower spell's Wilson lower bound is above 0.6 (OVERTURN), the same to swap back; ties keep the current order (the old overall-win-rate tie-break made equal spells jitter). Auto-adapt waits for 100 choices after a fresh start (AUTO_MIN). The options line shows "From your play (N choices): ..." where N is the weight that counts, (1 - d^n) / (1 - d): it levels off at ~722 (T:EffectiveChoices). Well Fed (XP food) and Well-Rested slots switch off at max level (GetMaxPlayerLevel; at login and on PLAYER_LEVEL_UP), unless switched by hand. Camp Benefits gives various stats and stays visible at any level (author, 2026-11-28). Real data 2026-11-28: Judgement / Holy Strike / Holy Shield / Consecration all ~55:45 against each other; the seal's pairs sat right at 0.5 and flipped.

- **1.0.9:** a spell learned for the first time on a character (`timeline.seen["Name-Realm"]`, stored by ID) joins the timeline at the end of the priority with "[Spell] added to the timeline. [Options]". The first run after the update and the first 5 s after login only remember the spellbook; new ranks and spells back after a respec keep their old setting; Hammer of Justice and Turn Undead (`D.NOT_ROTATION`) are never added by themselves. Unlearned spells already leave the timeline (it's built from the current spellbook).

- **1.1.0:** XP food rebuilt from the game's own tables (wago.tools, `tools/xp_food_from_game.py`): 115 items eaten with a "Nutritious Food / Drink" spell, each with its required level (`D.XP_FOOD`), and the 15 Well Fed buffs with the XP bonus (`D.XP_WELL_FED`). The old hand-made list had 8 wrong items and missed 41; the "well fed" tooltip check (also wrong: stat food says Well Fed too, and empty tooltips at login were cached as "no") is gone. Items a later patch adds are recognised by their eating spell name. Click eats only food the player's level allows, smallest count first. The food slot counts only an XP Well Fed. Bags are re-checked on BAG_UPDATE_DELAYED (at most once a second) and the food / bag slots switch accordingly unless switched by hand. Item slots (food, sleeping bag, campfire kit) show the item's icon and, under it, the count of the food a click eats / the bag's cooldown / the kit's cooldown or count. All of it uses plain numbers (GetItemCount, GetContainerItemID, GetItemCooldown) - no garbage.

- **After 1.1.0 (not released):** item slots look like the action bars: the count (food a click eats, campfire kits) in the bottom right corner of the icon, the sleeping bag's (and any item's) cooldown with the game's own Cooldown frame (sweep + numbers, `CooldownFrameTemplate`, set only on change; BAG_UPDATE_COOLDOWN + the 4/s timer). Nothing under item icons any more; Blessing / Righteous Fury keep the buff's time under the icon, Aura and Tracking show nothing. Priority changes: one chat line per swap; the once-per-login "Turn it off in [Options]" ends the last line.

## Releasing (GitHub + CurseForge)

Repository: https://github.com/kvval/ProtadinAssistant. The repository root is the addon; `tools/`, notes and texts are left out of the zip by `.pkgmeta`, `dist/` is not in git at all.

1. Bump `## Version:` in `ProtadinAssistant.toc`.
2. Update `CHANGELOG.md` - the packager uploads it as the release changelog.
3. Commit and push to `main`.
4. Flow: install into the client → the author tests in game → the author approves publishing → show him the changelog → after his OK on the text, tag and push the tag **as a separate final step**: `git tag -a v1.0.7 -m "Protadin Assistant 1.0.7" && git push origin v1.0.7`.
5. GitHub Actions (`.github/workflows/release.yml`) first runs `tools/run_all.sh` (installs lua5.1 on the runner; any failed check stops the release), then the BigWigs packager: it builds the zip and uploads it to CurseForge (project 1826638, from `X-Curse-Project-ID` in the toc) and to GitHub Releases.
6. Check the result with `tools/release_log.sh v1.0.7` ("Uploading ... Success!"). It reads the Actions log with the author's GitHub login from Git Credential Manager (allowed by him).

Needs the repository secret `CURSEFORGE` (a CurseForge API token, passed to the packager as CF_API_KEY, added by the author in GitHub: Settings → Secrets and variables → Actions).
Plain commits to `main` publish nothing. No alpha builds (the author doesn't want them). The CurseForge page description is not touched by the packager: paste `docs/curseforge-description.md` by hand when it changes.

To check what the CurseForge page shows: `curl https://api.cfwidget.com/wow/addons/protadin-assistant` (JSON with files, summary and description; can lag behind for files). The curseforge.com pages block scripts (403), and page fetchers return stale copies. A CurseForge Core API key is in `~/.config/protadin/curseforge-api-key` (outside the repo), but api.curseforge.com answered 403 with it on 2026-11-27.

GitHub repo settings worth having (author does them in the browser): About with description, website and topics; Wikis/Projects off; Issues on; PRs squash-only with auto-delete of head branches; no branch protection that requires PRs (pushes go straight to `main`). Only the owner can push or tag; outsiders can only fork, open PRs and issues.

## Open items

- [x] Dungeon run without Lua errors (author, 2026-11-27).
- [x] In-game clicks: minimap button, food, campfire kit look fine (author, 2026-11-27).
- [x] Camp Benefits spell ID 1229741 hardcoded in `Data.lua` (seen in game 2026-11-28).
- [x] `release.yml` runs `tools/run_all.sh` before the packager; first real run with v1.0.7 passed. Step results: `curl https://api.github.com/repos/kvval/ProtadinAssistant/actions/runs/<id>/jobs`.
- [ ] Optional: update `actions/checkout` to a Node 24 version when the deprecation warning starts to matter.
- [ ] Optional: in-combat garbage (~7 KB/s) could be cut ~30% more (buff scan, learning on cast) - not worth it now (author agreed to stop at 7 KB/s).
- [ ] Watch in game: how often the sticky order (1.0.8) changes the priority; tune OVERTURN if it's too rare.
- [x] 1.1.0 XP food / item slots checked in game by the author (2026-12-03).
- [ ] Unreleased after 1.1.0 (in the author's client since 2026-12-03): item slots like the action bars (count in the corner, game cooldown sweep on the sleeping bag) and one chat line per priority swap. Check in game, then release on the author's OK (next: 1.1.1).
- [ ] 1.0.9 auto-add of new spells is checked on the model only (author didn't respec yet): the first new spell should print "[Spell] added to the timeline. [Options]".
- [ ] Holy Shock on Forever (~10 s cooldown) can skip its cooldown (Light's Vigil mark / healed ally). In combat we only see casts, so after such a reset the timeline shows it still cooling until it's pressed. If the author takes it, see how much it bothers.
- Ideas, not planned: the same addon for other classes (warrior tank and shaman fit best). Rejected ideas: GCD sweep on the hint, "expiring soon" colours, error-catch wrapper, minimap learning-status line, undo button.

## Working agreements

- Design is discussed first; code is written only after an explicit go-ahead.
- UI texts are short and clear for someone who just installed the addon. Show a mock-up or table before big UI changes.
- Public texts (CurseForge) are written in the author's own voice: direct, plain, hyphen dashes, no marketing gloss.
- Don't promise in public texts what hasn't been verified in game.
- Public texts: say what the addon does (no lists of what it doesn't), capitalize buff and feature names, keep it short.
- Talk to the author on "ты".
- CurseForge page: the author edits it himself (removed "No other addons needed." on 2026-11-28); keep `docs/curseforge-description.md` in sync with what he has there.

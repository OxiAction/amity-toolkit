# Changelog

## [1.2.0] - 2026-12-03

New modules:

- **Druid Mana Bar**: druids only. A mana bar right below the one on your portrait that keeps showing your mana in Cat, Bear and other forms. Unlock it in the panel to drag it anywhere; it keeps its place relative to the player frame. Pick the text (`100/200 50%`, `100/200`, `50%` or none), its width and height, and whether it also shows in caster form.
- **Profession Money Cooldowns**: a small movable icon that glows heavily when one of your gold-making cooldowns is ready: Transmute: Arcanite, Transmute: Legionite, Mooncloth or the Salt Shaker. Hover over it to see the days and hours left for each one this character has. Off by default.

## [1.1.1] - 2026-11-29

Changes:

- **Bug fix - LFG Role Filter**: fixed the "attempt to perform boolean test on local 'hasSelf' (a secret boolean value, while execution tainted by 'Amity')" error, which left the Looking For Group browse list empty when it refreshed during a fight. The game hides listing details from addons in combat, so the role filter now pauses while you're fighting. The list shows everything and the counter reads "filter paused". Filtering resumes on the next refresh after combat.

## [1.1.0] - 2026-11-27

New modules:

- **Pet Buffs Tracker**: the raid-style pet frames show no buffs. Add spells by name in the panel, e.g. Rejuvenation or Renew, and their icon appears on the pet's frame with a duration swipe and countdown, like on party members. Optionally only your own buffs, and also on the pet frame by your portrait and the party pet frames.

Changes:

- **Bug fix - Bar Text**: fixed the constant "Interface action failed because of an AddOn" messages while you have a target or target-of-target. They also showed up a lot while using the Looking For Group tool.
- **Bug fix - LFG Player Location**: an error while showing a player's zone can no longer stop the Looking For Group browse list from showing the remaining players.

## [1.0.4] - 2026-11-18

Changes:

- **Chat Timestamps**: fixed a flood of "attempted to iterate a table that cannot be accessed while tainted (execution tainted by 'Amity')" errors, mostly in battlegrounds like Alterac Valley. The module now uses Blizzard's own chat timestamp setting (Options > Social) and takes it over while it is on. When you switch the module off, your previous setting comes back at the next login. The 12 hour formats now show a leading zero, e.g. `02:17 PM`.

## [1.0.3] - 2026-11-16

Changes:

- **Auto Replace Enchant**: using an armor kit on an already enchanted item no longer shows the "Amity has been blocked from an action only available to the Blizzard UI" error. The game doesn't let addons confirm item enchants, so armor kits, weapon oils and sharpening stones now show the normal prompt. Enchants cast from the Enchanting window are still confirmed automatically.
- **Auto Replace Enchant**: right-clicking a recipe (or any other item) in your bags no longer shows the "blocked from an action only available to the Blizzard UI" error while the module is on.

## [1.0.2] - 2026-11-13

Changes:

- **Overpower Alert** in Berserker Stance now also works in a group when no one else can be attacking your target: group members who are far away, out of range, dead, offline or on another target (and their pets) no longer block the alert.

## [1.0.1] - 2026-11-11

Changes:

- **Overpower Alert** now also works in Berserker Stance while you play solo: when your target dodges, the icon appears so you can switch to Battle Stance in time. It stays hidden while Overpower's cooldown would outlast the window, is tinted blue when the stance swap would leave too little rage (Tactical Mastery), and ends when you change target. In a group the game doesn't tell whose attack was dodged, so there it only works in Battle Stance.

## [1.0.0] - 2026-11-10

New modules:

- **Revenge Alert - Warrior**: movable Revenge icon with a 5 second countdown when you block, dodge or parry. Warriors only; inactive on other classes.
- **Chat Timestamps**: the time, e.g. `14:17`, in front of every chat message. Choose 24 or 12 hour format, with or without seconds, brackets and gray colour.
- **Battle Shout Alert - Warrior**: movable, flashing Battle Shout icon while the buff is not active or about to run out (30 seconds before by default, adjustable), with its own alert sound and an optional "only in combat" setting. Warriors only; inactive on other classes.
- **Auto Replace Enchant**: skips the "replace this enchant?" prompt and enchants right away, handy for levelling Enchanting. Off by default, because it can overwrite a good enchant without warning. Enchanting an item in the trade window still asks.

Changes:

- The Overpower and Revenge icons are moved separately. Each alert has its own tab in the panel with its own on/off switch, alert sound, and unlock, test and reset position buttons.
- The Overpower and Revenge icons also appear when you don't have the rage to use the spell, tinted blue until you do.
- Fixed the Overpower icon disappearing after its 5 seconds while the spell was still usable because the target dodged again. The countdown now starts over.
- The Looking For Group browse list now shows each player's current location next to the game type (the leader's location for groups). Always on, no settings.

## [0.1.0-beta] - 2026-10-23

First beta of **Amity Toolkit** with four modules:

- **Bar Text**: always-on health / resource text as `100/200 50%`, `100/200` or `50%` on the player, target and target-of-target frames.
- **Auction Item Level**: sortable iLvl column in the auction house browse results.
- **LFG Role Filter**: Tank / Healer / DPS filter buttons in the Looking For Group browse list.
- **Overpower Alert - Warrior**: movable Overpower icon with a 5 second countdown when your target dodges. Warriors only; inactive on other classes.

Also included:

- The Amity panel (`/amity`, minimap button or addon compartment): an overview plus one tab per module with its on/off switch, description and settings. The panel can be moved and stays open until closed.
- All settings live in one saved variable (`AmityDB`).

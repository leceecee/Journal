# Fixes after 1.0.0

From a full review of 1.0.0. Fixes only: no redesigns. Each fix is ticked with the commit that made it.
Items marked *skipped* would need a redesign and are left as they are.

## Blockers
- [x] 1. Services acts on people who never asked: invites declined and turned around, everyday words read as cities, friends and guild not excluded, a party turned into a raid, no pause in instances, battlegrounds or combat
- [x] 2. Adverts and customer removal run off any key press
- [x] 3. Marking yourself takes over every key
- [x] 4. The "took the portal without paying" block can catch innocent players and is shared by default; anyone can send reports
- [x] 5. NOTICE.md gives the boss pictures the wrong licence
- [x] 6. Recipe sources: vendors listed as droppers, recipes from chests lost, quest-reward recipes "unknown"

## Major
- [x] 7. Services after /reload: switches on, shop closed; "Post ad" can open the shop while Portals is off
- [x] 8. Whisper text stored with every service off, with no age limit and no way to clear it
- [x] 9. Journal still presents itself as PortalShop (network name, update message, settings import)
- [x] 10. Two request engines with different safety rules (*the merge is skipped*; both get the same checks)
- [ ] 11. Services never tested live (needs the owner, with real players)
- [x] 12. Every kill, loot or money change rebuilds the open book; search runs the whole game on each keystroke and keeps its results (*loading data on demand is skipped*)
- [x] 13. Export's "Copy code" points to a viewer that isn't shipped
- [x] 14. Gold and Diary: a 0 purse at login, false standings while loading, other characters' sales counted
- [ ] 15. Check in game: shift-click quest links, "Copy code", quest level colours
- [x] 16. Seasonal and event quests never "Available", even during the event
- [x] 17. Rewards of quests not picked up show the database's full XP, even at level 60
- [x] 18. Dungeon quest goals given as outdoor coordinates with no "inside"
- [x] 19. World tab inside a dungeon says no quests start there
- [x] 20. The pursue star also means "a place you marked" (*a rework of the star is skipped*)
- [x] 21. Ammo and bombs priced as one item; reputation for recipe vendors not shown; quotes and profit price materials differently
- [x] 22. First open: no word on the quest log key and quest clicks; one-line /journal help
- [x] 23. No changelog, no bug link, no version shown in game
- [x] 24. English clients only, not said on the page (*translation is skipped*)

## Minor
- [x] 25. .toc metadata: Author, X-License, X-Curse-Project-ID; PortalShop listed (*project ID left out until known; PortalShop kept: its saved takings are read*)
- [x] 26. NOTICE.md refers to files that aren't there; NorgannonDB has no link
- [x] 27. The book shrinks to about 78% at the default UI scale (check in game)
- [x] 28. The quest log key always opens Today, not the last page
- [ ] 29. Saved data has no version and grows forever (*versioning is skipped*)
- [x] 30. Trainer windows can attach a recipe to the wrong one of two with the same name
- [x] 31. Recipes the game doesn't have are counted in "You know X of Y"
- [x] 32. A hostile creature listed as a trainer; trainers seen by both sides flip between them
- [x] 33. Delete doesn't show the item's worth
- [x] 34. Hunters told "You know it" for ranks only an old pet had
- [x] 35. Quests matched to creatures by name
- [x] 36. The killing blow can come from the previous death
- [x] 37. No packaging script; the in-game probe for game data isn't kept
- [x] 38. CurseForge description errors (abandon/share, bank, Goldwright, Today list)
- [ ] 39. Satchel's Quest items and Leftovers use the old list; a raid with no quests leaves an empty page

## Polish
- [x] 40. Dead PortalShop code (unused Locale strings, demo stubs, version checks, promotional lines) — 188 unused strings removed (*the always-off demo switch and the sync version stay: removing them touches ten files, and the version is part of the protocol PortalShop mages speak*)
- [x] 41. Dead search code; /journal rehearse missing from help
- [x] 42. Duplicated helpers and misplaced comments (*merging helpers is skipped*; comments fixed)
- [x] 43. Text size not applied to search suggestions and tabs
- [x] 44. "Recipe: Recipe:", "Level 0" placeholders, a checkmark used for chest loot
- [x] 45. Items with the same name can't be told apart

## From the owner's game test, 2026-12-22

- [x] 46. Holiday quests said "Only during" while the holiday was on. This client's calendar shows November 2004 and has no Feast of Winter Veil at all. The holiday's dates now come from the game's holiday table (forever-db hol): Winter Veil runs from Dec 15, 06:00, for 432 hours.
- [x] 47. Lists of quests you are not on start folded ("Not yet", "Done", "Ready to pick up", ...) until you open them, and the choice is kept. A folded list opens while its quest is the one chosen.
- [x] 48. World tab, Items: each kind of reward is a folding list of its items; an item opens its quests.
- [x] 50. World tab, Items: starred items (your pursuits) first, greyed when none of their quests can be picked up or is in your log. An opened item has the star too.
- [x] 51. Starred items not open now were greyed only in their icon, which some icons already are: the row fades too.
- [x] 52. A quest's header lowercased names in its reason ("only during hallow's end"): only the first word is lowercased now.
- [x] 53. A category of only repeatable quests (Reputation: the Commendation Signets) read "Level 0, 0/0 done": it shows their level and "Repeatable".
- [x] 54. A giver standing in many towns (the Wonderform Operator) was named by the first listed, Dun Morogh for a Horde mage. Places and "nearest first" lists now go by real distance from you: Winter's Presents says Durotar.
- [x] 55. Winter Veil presents showed only under the Ironforge tree and as available before any present is out. QuestieDB and cMaNGOS put them under the Orgrimmar tree too; cMaNGOS spawns them in the "Winter Veil: Gifts" event (a game event forever-db confirms), from December 25, 16:00, for 195 hours. The same rule marks Midsummer's flame-stealing quests. The game's own holiday dates still come first.
- [x] 49. Children's Week (172, 1468) showed as available all year. No source marks it as an event quest, so a quest named exactly as a holiday in the game's holiday table is now that holiday's.

## For the game session (after all fixes)

- Done 2026-12-22: the client was asked about the 109 items of the seasonal recipes. 107 don't exist, and 108 recipes that make or need them are gone. The two "Deprecated" items do exist and are kept.
- Darkmoon Faire quests: the Prize Ticket (19182) was dropped because the client said it doesn't exist. Check a Faire quest's rewards when the Faire is on.
- #15, #16 (Winter Veil quests ready), #20 pin icons, #22 welcome, #23 settings footer, #27 book scale, #39 raid page.


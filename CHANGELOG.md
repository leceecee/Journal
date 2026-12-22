# Journal changelog

## 1.1.1 (2026-12-22)

- Winter Veil presents (Carefully Wrapped Present and the like) are under the Orgrimmar tree too, and wait for the gifts on December 25. Midsummer's flame-stealing quests wait for Midsummer.
- A quest whose giver stands in many towns names the one closest to you, and "nearest first" lists go by real distance.
- Starred items on the World tab that are not open to you now fade, not only their icon.
- A quest's header keeps the capitals of names: "only during Hallow's End".
- The Reputation category (Commendation Signets, all repeatable) shows level 60 and "Repeatable", not "Level 0, 0/0 done".

## 1.1.0 (2026-12-22)

Fixes from a full review of 1.0.0. Problems and ideas: https://github.com/leceecee/Journal/issues

### Services
- Services acts only on people who ask: a short city word inside a sentence ("lol og") is not a request, and friends, guild and Battle.net friends are never invited unless they ask outright. A party invite from someone who is not a customer is left to you.
- Nothing is invited during a fight or inside an instance; a raid is made only when the group is all customers.
- No key press is taken over: the cast button removes served customers on your next cast instead, and the automatic advert is gone.
- No player is blocked or reported on a guess: someone who may have left without paying is noted, with a click to block if you choose; paying first is asked only after at least two other mages have reported them, and sharing reports is off until turned on.
- Services are off after a reload as after a login, and an advert never opens the shop on its own.
- Private whispers are counted, never kept; requests heard are forgotten after 30 days, and "Forget everything heard" clears them at once.
- Word to other mages stays quiet while off, and settings that speak for you are not brought over from PortalShop.
- Both ways of taking requests follow the same rules.

### Quests and places
- Event quests are ready while their holiday is on ("Only during Feast of Winter Veil" otherwise). This is read from the game's calendar and from the game's own holiday dates, since the calendar leaves some holidays out. Children's Week quests now wait for Children's Week.
- Dungeon goals say "inside The Deadmines", with the entrance; the World tab inside a dungeon lists that dungeon's quests.
- Experience for quests not yet picked up: none at the level cap, otherwise "up to", as the game gives less when you are well above the quest.
- Marked places wear a map pin; the star means pursuing only.
- Quest lists you are not on start folded ("Not yet", "Done" and the like) until you open them, and stay as you leave them. A folded list opens while its quest is the one chosen.
- World tab, Items: each kind of reward folds open to its items, and an item lists its quests. Your starred items come first, greyed when none of their quests is open to you now.
- A creature with a common name lists only the quests for the one at that place.
- Quests and items are always shown by their real names: never "Quest 123", "Item 123" or "Level 0". One the game has not loaded yet appears once it answers.
- Items the game says do not exist are gone from the quests: the Darkmoon Faire Prize Ticket reward and one goal of Seasoned Wolf Kabobs.
- Two creatures listed as "Unknown" have their real names.

### Crafts and gold
- How many one craft makes comes from the game itself: Thorium Shells and Mithril Slugs make 200, Rough Copper Bombs 2 (103 recipes make more than one).
- Recipe sources: vendors are no longer listed as droppers; chests and quest rewards count.
- Profit and service quotes price materials the same way (auction or vendor, the lower).
- Recipe vendors that need reputation say which standing.
- Gold and Diary: a purse read as 0 at login, standings misread while loading, and other characters' service sales no longer count.
- Trainers: recipes that share a name are matched by skill, and a trainer of both sides is kept as such. A mob that drops money is never taken for a vendor.
- The recipe count leaves out recipes no one has recorded a way to learn. Recipes this game does not have are gone: 108 seasonal ones whose items the client says do not exist.
- Pet skills: ranks come from Beast Training once it has been read.
- Delete asks with the item's vendor and auction price.
- Items that share a name say what tells them apart (item level, level needed, or ID). Artifact and Heirloom items name their quality.

### The book
- Less work while you play: nothing is rebuilt during a fight, and search waits for you to stop typing.
- Export gives readable text only.
- A word on first login about which key opens the book; /journal help one command a line (rehearse included); the version and this page's address in the settings.
- The book reopens on the page you left.
- The killing blow on the death list comes from the newest recap.
- Search suggestions follow the text size setting.
- The boss pictures name their artists and where each picture is from (Media/Bosses/CREDITS.md).

## 1.0.0

First release.

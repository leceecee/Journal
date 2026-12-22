# Journal changelog

## Next release (not yet released)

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
- Event quests are ready while their holiday is on, read from the game's calendar ("Only during Feast of Winter Veil" otherwise).
- Dungeon goals say "inside The Deadmines", with the entrance; the World tab inside a dungeon lists that dungeon's quests.
- Experience for quests not yet picked up: none at the level cap, otherwise "up to", as the game gives less when you are well above the quest.
- Marked places wear a map pin; the star means pursuing only.

### Crafts and gold
- How many one craft makes comes from the game itself: Thorium Shells and Mithril Slugs make 200, Rough Copper Bombs 2 (103 recipes make more than one).
- Recipe sources: vendors are no longer listed as droppers; chests and quest rewards count.
- Profit and service quotes price materials the same way (auction or vendor, the lower).
- Recipe vendors that need reputation say which standing.
- Gold and Diary: a purse read as 0 at login, standings misread while loading, and other characters' service sales no longer count.

### The book
- Less work while you play: nothing is rebuilt during a fight, and search waits for you to stop typing.
- Export gives readable text only.
- A word on first login about which key opens the book; /journal help one command a line; the version and this page's address in the settings.

## 1.0.0

First release.

-- Ported from PortalShop (UI/Settings.lua): every setting of the shop, with PortalShop's own texts.
-- Only the lists and their rules are kept; Journal's Services pages show them in its own way.
local _, journal = ...
local ns = journal.Shop

local L = ns.L

local Settings = {}
ns.Settings = Settings

Settings.MARK_NAMES = { "Star", "Circle", "Diamond", "Triangle", "Moon", "Square", "Cross", "Skull" }
Settings.RUNE_WARN_MAX = 100
Settings.RUNE_WARN_SOFT_MAX = 20
Settings.REPLY_DELAY_MAX = 10
Settings.AD_EVERY_MAX = 3600
Settings.AD_EVERY_SOFT_MAX = 600

local function profile()
  return ns.db.profile
end

function Settings.Changed()
  ns.addon:SendMessage(ns.SETTINGS_CHANGED)
  ns.Changed()
end

function Settings.IsOn(entry)
  if entry.get then return entry.get() end
  return profile()[entry.key] == true
end

function Settings.Turn(entry, on)
  if entry.set then entry.set(on) else profile()[entry.key] = on end
  Settings.Changed()
end

function Settings.SetPrice(text)
  local copper = ns.Money.Parse(text)
  if not copper or copper <= 0 then return false end
  profile().price = copper
  return true
end

function Settings.SetSupplyPrice(text)
  local copper = ns.Money.Parse(text)
  if not copper or copper <= 0 then return false end
  profile().supplyPrice = copper
  return true
end

function Settings.SetPickupPrice(text)
  local copper = ns.Money.Parse(text)
  if not copper or copper <= 0 then return false end
  profile().pickupPrice = copper
  return true
end

function Settings.SetKey(text)
  text = string.upper(string.gsub(text or "", "%s+", ""))
  profile().castKey = text == "NONE" and "" or text
  journal.ApplyCastKey()
end

function Settings.SetRuneWarn(value)
  local amount = tonumber(value)
  if not amount or amount < 0 then return end
  profile().runeWarn = math.min(Settings.RUNE_WARN_MAX, math.floor(amount))
end

function Settings.SetReplyDelay(value)
  local seconds = tonumber(value)
  if not seconds or seconds < 0 then return end
  profile().replyDelay = math.min(Settings.REPLY_DELAY_MAX, math.floor(seconds))
end

function Settings.SetAdEvery(value)
  local seconds = tonumber(value)
  if not seconds then return end
  profile().adEvery = math.max(ns.Ads.GAP_MIN, math.min(Settings.AD_EVERY_MAX, math.floor(seconds)))
end

function Settings.SetAdText(text)
  profile().adText = ns.Templates.IsBlank(text) and "" or text
end

function Settings.SetMark(index)
  profile().markIcon = (index - 1) % #Settings.MARK_NAMES + 1
end

function Settings.MarkName(index)
  return L[Settings.MARK_NAMES[index or profile().markIcon]]
end

function Settings.ChannelSummary()
  local names = {}
  for _, channel in ipairs(ns.Ads:Channels()) do
    if channel.on then names[#names + 1] = ns.Templates.ChannelBase(channel.name) end
  end
  return #names > 0 and table.concat(names, ", ") or L["None"]
end

function Settings.AdPreview()
  return ns.Ads:Text()
end

function Settings.SetMessage(key, text)
  ns.Messages:SetText(key, text)
end

function Settings.ResetMessage(key)
  ns.Messages:SetText(key, "")
  Settings.Changed()
end

function Settings.TurnMessage(key, on)
  ns.Messages:Turn(key, on)
  Settings.Changed()
end

function Settings.MessageState(key)
  if not ns.Messages:IsOn(key) then return L["Off"] end
  if ns.Messages:IsCustom(key) then return L["Edited"] end
  return L["On"]
end

function Settings.MessageFills(key)
  local names = ns.Messages:Fills(key)
  if #names == 0 then return L["Nothing is filled in."] end
  return string.format(L["Filled in: %s"], table.concat(names, " "))
end

function Settings.MessagePreview(key)
  return table.concat(ns.Messages:Preview(key), "\n\n")
end

function Settings.ResetEarnings()
  ns.Database.ResetStats()
  ns.Print(L["Earnings cleared."])
  Settings.Changed()
end

function Settings.ClearBlocked()
  ns.Database.ClearBlocked()
  ns.Reports.ForgetAll()
  ns.Print(L["Block list cleared."])
  Settings.Changed()
end

Settings.CUSTOMERS = {
  { key = "autoInvite", text = L["Invite people who whisper you"], hint = L["On: invited and answered at once. Off: they wait in the Shop Window for your click."] },
  {
    key = "quiet", text = L["Only invite, send no whispers"],
    hint = L["Every whisper stays off, the price and short payments too. Your texts on the Whispers page are kept."],
  },
  {
    key = "holdWhileOpen", text = L["Pause while a portal is open"],
    hint = L["No invites, ads or offers until it closes."],
  },
  { key = "readChannels", text = L["Watch Trade, General, say and yell"], hint = L["Off: only whispers are heard."] },
  {
    key = "autoOffer", text = L["Whisper an offer to people asking in chat"],
    hint = L["One whisper per player every 30 minutes. They get the invite once they answer."],
  },
  {
    key = "inviteChat", text = L["Invite people asking in chat right away"],
    hint = L["Say, yell, General and routes from your city. Off: they wait in the Shop Window. Unasked invites can get you reported."],
  },
  { key = "declineInvites", text = L["Decline group invites and invite them instead"], hint = L["You stay the leader, so your portal works for the whole group."] },
  {
    key = "retryBusy", text = L["Invite again until they leave their group"],
    hint = L["Off: one invite, and a whisper asking them to message you once they are free."],
  },
}

Settings.GROUP = {
  { key = "autoRaid", text = L["Turn the group into a raid when it is full"] },
  { key = "markSelf", text = L["Put a raid mark on yourself in a group"], hint = L["So customers can find you in a crowd."] },
  { key = "autoKick", text = L["Remove served customers on your next key press"], hint = L["Your key, below: the game lets a group change only on a key press."] },
  {
    key = "pickUp", text = L["Pick up people from other cities"],
    hint = L["They pay the pickup price. Your key takes you to their inn with a Scroll of Liminal Passage."],
  },
  { key = "paidSound", text = L["Coin sound when someone has paid in full"] },
}

Settings.RUNES = {
  {
    key = "runesFree", text = L["My portals cost no rune"],
    hint = L["Legacy points or a talent: no rune warnings, no out of runes whisper. Turns on by itself."],
  },
}

Settings.WINDOW = {
  {
    key = "minimapButton", text = L["Show the minimap button"],
    get = function() return not profile().minimap.hide end,
    set = function(on) profile().minimap.hide = not on end,
  },
}

Settings.MAGES = {
  {
    key = "sync", text = L["Work together with other mages selling portals"],
    hint = L["Mages in the same city skip a customer one of them already has. Needs a hidden channel while open."],
    set = function(on)
      profile().sync = on
      ns.Sync:Apply()
    end,
  },
  {
    key = "shareReports", text = L["Share scam reports with other mages"],
    hint = L["Name, reason and time of players who took a portal unpaid. Never in public chat."],
  },
  {
    key = "payFirst", text = L["Reported players pay before the invite"],
    hint = L["Players other mages reported get a whisper to trade you first."],
  },
}

Settings.SUPPLIES = {
  {
    key = "supplies", text = L["Sell food and water"],
    hint = L["Whispers and chat asking for conjured food or water become orders. Nobody is invited for them."],
    set = function(on)
      profile().supplies = on
      if on then return end
      ns.Supplies:Clear()
      if ns.Session:IsOpen() and not ns.Session:CanOpen() then ns.Session:SetOpen(false) end
    end,
  },
  {
    key = "supplyFill", text = L["Put orders into the trade"],
    hint = L["Your best rank goes in when they trade you, or the level they named. You still click Accept."],
  },
  { key = "adSupplies", text = L["Mention food and water in your ads"] },
}

Settings.MESSAGES = {
  {
    title = L["First reply"],
    { key = "quote", text = L["Price"], hint = L["They asked for a city you have. The invite goes out with it."] },
    { key = "ask", text = L["Price and where to"], hint = L["They want a portal but named no city."] },
    {
      key = "quoteHeld", text = L["Price, portal open"],
      hint = L["Instead of the price while a portal is open and invites wait."],
    },
    {
      key = "askHeld", text = L["Where to, portal open"],
      hint = L["Instead of price and where to while a portal is open and invites wait."],
    },
    { key = "mine", text = L["They invited you"], hint = L["You decline their group invite and invite them instead."] },
    {
      key = "mineHeld", text = L["They invited you, portal open"],
      hint = L["Instead of the one above while a portal is open and invites wait."],
    },
  },
  {
    title = L["City"],
    { key = "which", text = L["Which city"], hint = L["They named more than one city you have."] },
    { key = "confirm", text = L["City named"], hint = L["They named the city after your first reply."] },
    { key = "confirmPaid", text = L["City named, paid"], hint = L["They named the city after paying."] },
    { key = "unknown", text = L["City you can't open"], hint = L["They asked for a city you have no portal to."] },
    {
      key = "elsewhere", text = L["Leaving from elsewhere"],
      hint = L["They want a portal from a city you are not in."],
    },
    { key = "askPaid", text = L["Paid, no city yet"], hint = L["They paid before naming a city."] },
  },
  {
    title = L["Payment"],
    { key = "short", text = L["Not enough"], hint = L["They traded less than the price."] },
    { key = "thanks", text = L["Thanks"], hint = L["They paid in full. The portal comes next."] },
    { key = "payFirst", text = L["Pay first"], hint = L["Other mages reported them. They pay before the invite."] },
    { key = "thanksOpen", text = L["Thanks, portal open"], hint = L["They paid while their portal is already open."] },
    { key = "open", text = L["Portal open"], hint = L["You opened the portal they paid for."] },
  },
  {
    title = L["Chat offers"],
    { key = "offer", text = L["Offer"], hint = L["Someone asked in chat for a city you have."] },
    { key = "offerAny", text = L["Offer, no city"], hint = L["Someone asked in chat without naming a city."] },
  },
  {
    title = L["Problems"],
    {
      key = "busy", text = L["In a group"],
      hint = L["Your invite failed because they are in a group. They are invited again on their own."],
    },
    {
      key = "busyAsk", text = L["In a group, one invite"],
      hint = L["Your invite failed because they are in a group, and Invite again is off."],
    },
    { key = "noRunes", text = L["Out of runes"], hint = L["You have no Rune of Portals left."] },
    { key = "wrongCity", text = L["Wrong city"], hint = L["They joined from another zone and are removed."] },
  },
  {
    title = L["Pickups"],
    {
      key = "pickup", text = L["Pickup"],
      hint = L["They joined from another zone and Pick up people from other cities is on."],
    },
    {
      key = "pickupOffer", text = L["Offer"],
      hint = L["Someone in another town asked in chat for a city you have. Needs a scroll in your bags."],
    },
    {
      key = "pickupOfferAny", text = L["Offer, no city"],
      hint = L["Someone in another town asked in chat without naming a city."],
    },
    { key = "pickupQuote", text = L["Price"], hint = L["Someone in another town whispered you for a city you have."] },
    {
      key = "pickupAsk", text = L["Price and where to"],
      hint = L["Someone in another town wants a portal but named no city."],
    },
    { key = "pickupComing", text = L["On my way"], hint = L["You started the scroll to their inn."] },
    {
      key = "away", text = L["Price, on a pickup"],
      hint = L["Instead of the price while you are on a pickup and invites wait."],
    },
    {
      key = "awayAsk", text = L["Where to, on a pickup"],
      hint = L["Instead of price and where to while you are on a pickup and invites wait."],
    },
    {
      key = "pickupRest", text = L["Go into the inn"],
      hint = L["The scroll failed because they are not resting yet."],
    },
  },
  {
    title = L["Food & water"],
    {
      key = "supplyQuote", text = L["Food and water price"],
      hint = L["They asked only for food or water. Nobody is invited, they just trade you."],
    },
    {
      key = "supplyAdded", text = L["Food and water added"],
      hint = L["They asked for a portal and food or water. Both go into one trade."],
    },
    { key = "supplyOffer", text = L["Food and water offer"], hint = L["Someone asked in chat for food or water."] },
    { key = "supplyThanks", text = L["Food and water thanks"], hint = L["They paid for their food or water."] },
  },
}

Settings.ADS = {
  { key = "adYell", text = L["Yell it too"], hint = L["Everyone around you hears it. Yell spam gets reported fast."] },
  { key = "autoAd", text = L["Repeat the ad on your next key press"] },
  {
    key = "adPickup", text = L["Mention pickups in your ads"],
    hint = L["Only while Pick up people from other cities is on and a scroll is in your bags."],
  },
}

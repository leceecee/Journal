-- What things are worth: your own auction scans (Auctionator), the market of your
-- realm type (Goldwright), or a vendor. Every one of those addons is optional.
local _, ns = ...

local CALLER = "Journal"
local FRESH_DAYS = 3 -- own scans older than this give way to Goldwright
local ABSURD = 3 -- a lone listing this many times above the market is ignored
local AUCTION_CUT = 0.05

local known = {} -- [itemID] = price details, until the book refreshes

-- Short enough for a list: gold and silver, without copper once there is gold.
function ns.Money(copper)
	copper = math.floor(copper + 0.5)
	local sign = copper < 0 and "-" or ""
	copper = math.abs(copper)
	if copper >= 1000000 then
		copper = copper - copper % 10000
	elseif copper >= 10000 then
		copper = copper - copper % 100
	end
	return sign .. GetMoneyString(copper, true)
end

-- Money with a word after it. The game draws its coins 2 px to the right (GOLD_AMOUNT_TEXTURE),
-- over the space that follows: one more space keeps the word clear of the coin.
function ns.MoneyThen(copper)
	return ns.Money(copper) .. " "
end

local function OwnScan(itemID)
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if api and api.GetAuctionPriceByItemID then
		return api.GetAuctionPriceByItemID(CALLER, itemID), api.GetAuctionAgeByItemID(CALLER, itemID)
	end
end

local function Side()
	return UnitFactionGroup("player") == "Horde" and "H" or "A"
end

local function Market(itemID)
	local data = Goldwright and Goldwright.ItemData and Goldwright.ItemData(itemID)
	return data and data[Side()] or nil
end

local function VendorPrice(itemID)
	-- Asking for an item the game answered for but never loaded only asks again: Journal's own figure then.
	local isLost = ns.ItemAnswered(itemID) and C_Item.IsItemDataCachedByID and not C_Item.IsItemDataCachedByID(itemID)
	local price = not isLost and select(11, C_Item.GetItemInfo(itemID)) or nil
	local item = ns.LoreItem(itemID)
	return price or (item and item.sell) or 0
end

-- { auction, age, market, average, soldPerDay, vendor, value }, value being the best you can get for one.
function ns.PriceInfo(itemID)
	local info = known[itemID]
	if info then
		return info
	end
	info = { vendor = VendorPrice(itemID) }
	info.auction, info.age = OwnScan(itemID)
	local market = Market(itemID)
	if market then
		-- Goldwright's own rate, so both tooltips give one number: proven sales when it has them.
		info.market, info.average = market.mv, market.avg30
		info.soldPerDay = Goldwright.SellRate and Goldwright.SellRate(market) or market.soldPerDay
	end
	local price = info.auction
	if price and info.market and ((info.age or 0) > FRESH_DAYS or price > info.market * ABSURD) then
		price = info.market
	end
	price = price or info.market
	info.price = price
	info.isMarket = price ~= nil and price == info.market and price ~= info.auction
	info.value = math.max(info.vendor, price and price * (1 - AUCTION_CUT) or 0)
	known[itemID] = info
	return info
end

function ns.ForgetPrices()
	wipe(known)
end

-- What one is worth to you, after the auction house's cut.
function ns.Value(itemID)
	return ns.PriceInfo(itemID).value
end

-- What one costs to buy, or nil.
function ns.Cost(itemID)
	local info = ns.PriceInfo(itemID)
	return info.price
end

local function AgeText(days)
	if not days then
		return ""
	elseif days < 1 then
		return ", seen today"
	end
	return (", seen %d day%s ago"):format(days, days == 1 and "" or "s")
end

-- Where a set of prices comes from, in a few words: "your scans, up to 2 days old,
-- and market values". vendorPrices: [itemID] = true for items bought from a vendor.
function ns.PriceSourceText(itemIDs, vendorPrices)
	local oldest, isMarket, isVendor, scans = nil, false, false, 0
	for _, itemID in ipairs(itemIDs) do
		local info = ns.PriceInfo(itemID)
		if vendorPrices and vendorPrices[itemID] then
			isVendor = true
		elseif info.isMarket then
			isMarket = true
		elseif info.auction then
			oldest, scans = math.max(oldest or 0, info.age or 0), scans + 1
		end
	end
	local parts = {}
	if oldest then
		local scan = scans == 1 and "your scan" or "your scans"
		if oldest < 1 then
			table.insert(parts, scan .. " from today")
		else
			table.insert(parts, ("%s, %s%d day%s old"):format(scan, scans == 1 and "" or "up to ", oldest, oldest == 1 and "" or "s"))
		end
	end
	if isMarket then
		table.insert(parts, "market values")
	end
	if isVendor then
		table.insert(parts, "vendor prices")
	end
	return #parts > 0 and table.concat(parts, " and ") or nil
end

-- Everything known about a price, one line for each source.
function ns.PriceLines(itemID)
	local info, lines = ns.PriceInfo(itemID), {}
	if info.auction then
		table.insert(lines, ("Auction house: %s%s"):format(ns.Money(info.auction), AgeText(info.age)))
	end
	if info.market then
		table.insert(lines, ("Market value: %s"):format(ns.Money(info.market)))
	end
	if info.average then
		table.insert(lines, ("30-day average: %s"):format(ns.Money(info.average)))
	end
	if info.soldPerDay then
		table.insert(lines, info.soldPerDay < 1 and "Less than one sells each day" or math.floor(info.soldPerDay + 0.5) == 1 and "About 1 sells each day on your kind of realm" or ("About %s sell each day on your kind of realm"):format(BreakUpLargeNumbers(math.floor(info.soldPerDay + 0.5))))
	end
	if info.vendor > 0 then
		table.insert(lines, ("Sell to a vendor: %s"):format(ns.Money(info.vendor))) -- what a vendor pays you
	end
	return lines
end

-- { value or false, label } for each of the last 30 days, oldest first, or nil.
function ns.PriceHistory(itemID)
	local prices, from
	if Goldwright and Goldwright.History then
		prices, from = Goldwright.History(itemID, Side())
	end
	if not prices or not from then
		return nil
	end
	local days, count = {}, 0
	for day = 1, 30 do
		local price = prices[day]
		count = count + (price and 1 or 0)
		days[day] = { value = price or false, label = ns.Date("%d %B", from + (day - 1) * 86400) }
	end
	return count > 1 and days or nil
end

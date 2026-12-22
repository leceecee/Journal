-- Deletes one stack of a leftover item, after a confirmation click.
local _, ns = ...

local DELETABLE = { leftover = true, unknown = true }

function ns.Print(message)
	print("|cffe7c66cJournal:|r " .. message)
end

function ns.CanDelete(item)
	return DELETABLE[item.status] or false
end

-- The item may have moved, or become needed, while the question was open.
local function IsStillDeletable(itemID)
	for _, item in ipairs(ns.Collect().items) do
		if item.id == itemID then
			return ns.CanDelete(item)
		end
	end
	return false
end

local function DeleteStack(item)
	local bag, slot, count = ns.FindStack(item.id)
	if not bag or count ~= item.stack or not IsStillDeletable(item.id) then
		ns.Print(item.name .. " has changed since you clicked it. Nothing was deleted.")
		return
	end
	if GetCursorInfo() then
		ns.Print("Put down what you are holding first. Nothing was deleted.")
		return
	end
	C_Container.PickupContainerItem(bag, slot)
	local kind, heldID = GetCursorInfo()
	if kind ~= "item" or heldID ~= item.id then
		ClearCursor()
		ns.Print("Could not pick up " .. item.name .. ". Nothing was deleted.")
		return
	end
	DeleteCursorItem()
	if CursorHasItem() then
		ClearCursor()
		ns.Print("The game did not allow deleting " .. item.name .. ".")
	else
		ns.Print(("Deleted %dx %s."):format(count, item.name))
	end
end

-- The game only allows deleting from a real click, which the Delete button is.
StaticPopupDialogs.JOURNAL_DELETE = {
	text = "Delete %s?\n\n%s",
	button1 = DELETE,
	button2 = CANCEL,
	OnAccept = function(_, item)
		DeleteStack(item)
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	showAlert = true,
}

function ns.ConfirmDelete(item)
	local _, _, stack = ns.FindStack(item.id)
	if not stack then
		ns.Print(item.name .. " is not available right now.")
		return
	end
	local reason = item.status == "leftover" and ("Its quest is completed: %s."):format(item.questTitle or ("quest " .. item.quest))
		or "No matching quest was found, so it might still be needed."
	if item.count > stack then
		reason = reason .. (" This is one stack of %d in total."):format(item.count)
	end
	local sell = select(11, C_Item.GetItemInfo(item.id)) -- what a vendor pays for one, as the game says
	if sell and sell > 0 then
		reason = reason .. (" A vendor pays %s for it."):format(GetMoneyString(sell * stack))
	end
	local auction = ns.PriceInfo(item.id).price
	if auction and auction > 0 then
		reason = reason .. (" About %s at the auction house."):format(GetMoneyString(auction * stack))
	end
	StaticPopup_Show("JOURNAL_DELETE", ("%dx %s"):format(stack, item.name), reason .. " This cannot be undone.",
		{ id = item.id, name = item.name, stack = stack })
end

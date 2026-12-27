package.path = package.path .. ";lua/?.lua"

local inspect = require('inspect')
local date = require('date')

-- Load Utils:
dofile("lua/Utils.lua")

-- Load DNAParser:
dofile("lua/DNAParser.lua")

-- Generate vismap from DNA files:
local dnaFiles = searchForDNAFiles()

VISMAP = {}
for _, filePath in ipairs(dnaFiles) do
    print(string.format('ToontownClient: Reading DNA File \"%s\"', filePath))
    parseDNAFile(filePath, VISMAP)
end
print("ToontownClient: Vismap successfully loaded.")

-- Read account bridge:
function readAccountBridge()
    local json = require("json")
    local io = require("io")

    -- TODO: Custom path.
    f, err = io.open("databases/accounts.json", "r")
    if err then
        print("ToontownClient: Returning empty table for account bridge")
        return {}
    end

    decoder = json.new_decoder(f)
    result, err = decoder:decode()
    f:close()
    assert(not err, err)
    print("ToontownClient: Account bridge successfully loaded.")
    return result
end

ACCOUNT_BRIDGE = readAccountBridge()

function saveAccountBridge()
    local json = require("json")
    local io = require("io")

    -- TODO: Custom path.
    f, err = io.open("databases/accounts.json", "w")
    assert(not err, err)
    encoder = json.new_encoder(f)
    err = encoder:encode(ACCOUNT_BRIDGE)
    assert(not err, err)
end

WHITELIST = {}
function readWhitelist()
    local io = require("io")
    local f, err = io.open("../resources/phase_3/etc/twhitelist.dat")
    assert(not err, err)
    for line in f:lines() do
        WHITELIST[line] = true
    end
end
readWhitelist()
print("ToontownClient: Successfully loaded whitelist.")

avatarSpeedChatPlusStates = {}

NAME_PATTERNS = {}

-- Read name patterns:
function readNamePatterns()
    local io = require("io")

    local f, err = io.open("../resources/phase_3/etc/NameMasterEnglish.txt")
    assert(not err, err)

    for line in f:lines() do
        if string.starts(line, "#") then
            goto continue
        end

        local parsed = {}

        -- Match any character except "*"
        for w in string.gmatch(line, "([^*]+)") do
            table.insert(parsed, w)
        end

        if #parsed ~= 3 then
            print(string.format("readNamePatterns: Invalid entry: %s", inspect(parsed)))
            goto continue
        end

        table.insert(NAME_PATTERNS, parsed[3])
        ::continue::
    end

    print("ToontownClient: Name patterns successfully loaded.")
end

readNamePatterns()

-- Load message types:
dofile("lua/MsgTypes.lua")

-- Load Toon DNA helpers:
dofile("lua/ToonDNA.lua")

function handleDatagram(client, msgType, dgi)
    -- Internal datagrams
    if msgType == TOONTOWNCLIENT_CHECK_ONLINE_FRIENDS then
        handleCheckFriendOnline(client, dgi)
    elseif msgType == TOONTOWNCLIENT_FRIEND_ONLINE then
        handleFriendOnline(client, dgi)
    elseif msgType == TOONTOWNCLIENT_FRIEND_OFFLINE then
        handleFriendOffline(client, dgi)
    elseif msgType == TOONTOWNCLIENT_MAKE_FRIEND then
        handleMakeFriend(client, dgi)
    elseif msgType == TOONTOWNCLIENT_REMOVE_FRIEND then
        handleClientRemoveFriend(client, dgi:readUint32())
    else
        client:warn(string.format("Received unknown server msgtype %d", msgType))
    end
end

function receiveDatagram(client, dgi)
    -- Client received datagrams
    msgType = dgi:readUint16()

    if msgType == CLIENT_HEARTBEAT then
        client:handleHeartbeat()
    elseif msgType == CLIENT_DISCONNECT then
        client:handleDisconnect()
    elseif msgType == CLIENT_LOGIN_TOONTOWN then
        handleLoginToontown(client, dgi)
    -- We have reached the only message types unauthenticated clients can use.
    elseif not client:authenticated() then
        client:sendDisconnect(CLIENT_DISCONNECT_GENERIC, "First datagram is not CLIENT_LOGIN_TOONTOWN", true)
    elseif msgType == CLIENT_ADD_INTEREST then
        handleAddInterest(client, dgi)
    elseif msgType == CLIENT_REMOVE_INTEREST then
        client:handleRemoveInterest(dgi)
    elseif msgType == CLIENT_GET_AVATARS then
        handleGetAvatars(client, false)
    elseif msgType == CLIENT_OBJECT_UPDATE_FIELD then
        client:handleUpdateField(dgi)
    elseif msgType == CLIENT_CREATE_AVATAR then
        handleCreateAvatar(client, dgi)
    elseif msgType == CLIENT_SET_NAME_PATTERN then
        handleSetNamePattern(client, dgi)
    elseif msgType == CLIENT_SET_AVATAR then
        handleSetAvatar(client, dgi)
    elseif msgType == CLIENT_GET_FRIEND_LIST then
        handleGetFriendList(client)
    elseif msgType == CLIENT_REMOVE_FRIEND then
        handleClientRemoveFriend(client, dgi:readUint32())
    elseif msgType == CLIENT_OBJECT_LOCATION then
        client:setLocation(dgi)
    elseif msgType == CLIENT_DELETE_AVATAR then
        handleClientDeleteAvatar(client, dgi)
    elseif msgType == CLIENT_GET_AVATAR_DETAILS then
        handleGetAvatarDetails(client, dgi, "DistributedToon", CLIENT_GET_AVATAR_DETAILS_RESP)
    elseif msgType == CLIENT_GET_PET_DETAILS then
        handleGetAvatarDetails(client, dgi, "DistributedPet", CLIENT_GET_PET_DETAILS_RESP)
    else
        client:sendDisconnect(CLIENT_DISCONNECT_GENERIC, string.format("Unknown message type: %d", msgType), true)
        return
    end

    if dgi:getRemainingSize() ~= 0 then
        client:sendDisconnect(CLIENT_DISCONNECT_OVERSIZED_DATAGRAM, string.format("Datagram contains excess data.\n%s", tostring(dgi)), true)
    end
end

function handleLoginToontown(client, dgi)
    local playToken = dgi:readString()
    local version = dgi:readString()
    local hash = dgi:readUint32()
    local tokenType = dgi:readInt32()
    local wantMagicWords = dgi:readString()

    if client:authenticated() then
        client:sendDisconnect(CLIENT_DISCONNECT_RELOGIN, "Authenticated client tried to login twice!", true)
        return
    end

    -- Check if version and hash matches
    if version ~= SERVER_VERSION then
        client:sendDisconnect(CLIENT_DISCONNECT_BAD_VERSION, string.format("Client version mismatch: client=%s, server=%s", version, SERVER_VERSION), true)
        return
    end

    if hash ~= DC_HASH then
        client:sendDisconnect(CLIENT_DISCONNECT_BAD_VERSION, string.format("Client DC hash mismatch: client=%d, server=%d", hash, DC_HASH), true)
        return
    end

    -- TODO: Make these configurable.
    local speedChatPlus = true
    local openChat = true
    local isPaid = true
    local dislId = 1
    local linkedToParent = false

    local accountId = ACCOUNT_BRIDGE[playToken]
    if accountId ~= nil then
        -- Query the account object
        client:getDatabaseValues(accountId, "Account", {"ACCOUNT_AV_SET", "CREATED", "LAST_LOGIN"}, function (doId, success, fields)
            if not success then
                client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, "The Account object was unable to be queried.", true)
                return
            end

            -- Update LAST_LOGIN
            fields.LAST_LOGIN = os.date("%a %b %d %H:%M:%S %Y")
            client:setDatabaseValues(accountId, "Account", {
                LAST_LOGIN = fields.LAST_LOGIN,
            })

            loginAccount(client, fields, accountId, playToken, openChat, isPaid, dislId, linkedToParent, speedChatPlus)
        end)
    else
        -- Create a new account object
        local account = {
            -- The rest of the values are defined in the dc file.
            CREATED = os.date("%a %b %d %H:%M:%S %Y"),
            LAST_LOGIN = os.date("%a %b %d %H:%M:%S %Y"),
        }

        client:createDatabaseObject("Account", account, DATABASE_OBJECT_TYPE_ACCOUNT, function (accountId)
            if accountId == 0 then
                client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, "The Account object was unable to be created.", false)
                return
            end

            -- Store the account into the bridge
            ACCOUNT_BRIDGE[playToken] = accountId
            saveAccountBridge()

            account.ACCOUNT_AV_SET = {0, 0, 0, 0, 0, 0}

            client:writeServerEvent("account-created", "ToontownClient", string.format("%d", accountId))

            loginAccount(client, account, accountId, playToken, openChat, isPaid, dislId, linkedToParent, speedChatPlus)
        end)
    end
end

function loginAccount(client, account, accountId, playToken, openChat, isPaid, dislId, linkedToParent, speedChatPlus)
    -- Eject other client if already logged in.
    local ejectDg = datagram:new()
    client:addServerHeaderWithAccountId(ejectDg, accountId, CLIENTAGENT_EJECT)
    ejectDg:addUint16(100)
    ejectDg:addString("You have been disconnected because someone else just logged in using your account on another computer.")
    client:routeDatagram(ejectDg)

    -- Subscribe to our puppet channel.
    client:subscribePuppetChannel(accountId, 3)

    -- Set our channel containing our account id
    client:setChannel(accountId, 0)

    client:authenticated(true)

    -- Store the account id and avatar list into our client's user table:
    local userTable = client:userTable()
    userTable.accountId = accountId
    userTable.avatars = account.ACCOUNT_AV_SET
    userTable.playToken = playToken
    userTable.isPaid = isPaid
    userTable.speedChatPlus = speedChatPlus
    userTable.openChat = openChat
    client:userTable(userTable)

    -- Log the event
    client:writeServerEvent("account-login", "ToontownClient", string.format("%d", accountId))

    -- Prepare the login response.
    local resp = datagram:new()
    resp:addUint16(CLIENT_LOGIN_TOONTOWN_RESP)
    resp:addUint8(0) -- Return code
    resp:addString("All Ok")
    resp:addUint32(dislId) -- accountNumber
    resp:addString(playToken) -- accountName
    resp:addUint8(1) -- accountNameApproved

    if openChat then
        resp:addString('YES') -- openChatEnabled, does not seem to be used
    else
        resp:addString('NO') -- openChatEnabled, does not seem to be used
    end

    resp:addString('YES') -- createFriendsWithChat
    resp:addString('YES') -- chatCodeCreationRule
    resp:addUint32(os.time()) -- sec
    resp:addUint32(os.clock()) -- usec

    if isPaid then
        resp:addString("FULL") -- access
    else
        resp:addString("VELVET") -- access
    end

    if speedChatPlus then
        resp:addString("YES") -- WhiteListResponse
    else
        resp:addString("NO") -- WhiteListResponse
    end

    resp:addString(os.date("%Y-%m-%d %H:%M:%S")) -- lastLoggedInStr
    resp:addInt32(math.floor(date.diff(account.LAST_LOGIN, account.CREATED):spandays())) -- accountDays

    if linkedToParent then
        resp:addString("WITH_PARENT_ACCOUNT") -- toonAccountType
    else
        resp:addString("NO_PARENT_ACCOUNT") -- toonAccountType
    end

    resp:addString(playToken) -- userName

    -- Dispatch the response to the client.
    client:sendDatagram(resp)
end

function handleAddInterest(client, dgi)
    local handle = dgi:readUint16()
    local context = dgi:readUint32()
    local parent = dgi:readUint32()
    local zones = {}
    while dgi:getRemainingSize() > 0 do
        local zone = dgi:readUint32()
        if zone == 1 then
            -- We don't want quiet zone.
            goto continue
        end

        table.insert(zones, zone)
        ::continue::
    end

    -- Replace street zone with vismap if exists
    if #zones == 1 then
        if VISMAP[tostring(zones[1])] ~= nil then
            zones = VISMAP[tostring(zones[1])]
        elseif zones[1] >= 22000 and zones[1] < 61000 then
            -- Handle Welcome Valley zones
            local welcomeValleyZone = zones[1]
            local hoodId = zones[1] - math.fmod(zones[1], 1000)
            local offset = math.fmod(welcomeValleyZone, 2000)
            -- Get original vismap
            if VISMAP[tostring(offset + 2000)] ~= nil then
                zones = table.shallow_copy(VISMAP[tostring(offset + 2000)])
                for i, v in ipairs(zones) do
                    local offset = math.fmod(zones[i], 2000)
                    zones[i] = offset + hoodId
                end
            end
        end
    end

    client:handleAddInterest(handle, context, parent, zones)
end

function handleGetAvatars(client, deletion)
    local userTable = client:userTable()
    local avatarList = userTable.avatars

    local retreivedFields = {}
    local expectingAvatars = {}
    local gotAvatars = {}

    local function gotAllAvatars()
        dg = datagram:new()
        local msgType = CLIENT_GET_AVATARS_RESP
        if deletion then
            msgType = CLIENT_DELETE_AVATAR_RESP
        end

        dg:addUint16(msgType)
        dg:addUint8(0) -- returnCode
        dg:addUint16(#gotAvatars) -- avatarTotal
        for index, fields in pairs(retreivedFields) do
            local wishNameState = fields.WishNameState[1]
            local wishName = fields.WishName[1]

            local aName = 0

            local wantName = ""
            local approvedName = ""
            local rejectedName = ""

            if wishNameState == "OPEN" then
                aName = 1
            end

            if wishNameState == "PENDING" then
                wantName = wishName
            end

            if wishNameState == "APPROVED" then
                approvedName = wishName
            end

            if wishNameState == "REJECTED" then
                rejectedName = wishName
            end

            dg:addUint32(fields.avatarId)
            dg:addString(fields.setName[1]) -- name
            dg:addString(wantName) -- wantName
            dg:addString(approvedName) -- approvedName
            dg:addString(rejectedName) -- rejectedName

            dg:addString(fields.setDNAString[1]) -- avDNA
            dg:addUint8(index - 1) -- avPosition
            dg:addUint8(aName) -- aName
        end

        client:sendDatagram(dg)
    end

    for index, avatarId in ipairs(avatarList) do
        if avatarId ~= 0 then
            -- Query the avatar object
            client:getDatabaseValues(avatarId, "DistributedToon", {"setName", "setDNAString", "WishNameState", "WishName"}, function (doId, success, fields)
                if not success then
                    client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, string.format("The DistributedToon object %d was unable to be queried.", avatarId), false)
                    return
                end

                fields.avatarId = avatarId
                retreivedFields[index] = fields
                table.insert(gotAvatars, {})
                if #gotAvatars == #expectingAvatars then
                    gotAllAvatars()
                end
            end)

            table.insert(expectingAvatars, avatarId)
        end

        if index == 6 and #expectingAvatars == 0 then
            -- We got nothing to do.
            gotAllAvatars()
        end
    end
end

function handleCreateAvatar(client, reader)
    local userTable = client:userTable()
    local accountId = userTable.accountId

    local contextId = reader:readUint16()
    local dnaString = reader:readString()
    local avPosition = reader:readUint8()

    if avPosition > 6 then
        -- Client sent an invalid av position
        client:sendDisconnect(CLIENT_DISCONNECT_GENERIC, "Invalid Avatar index chosen.", true)
        return
    end

    if userTable.avatars[avPosition + 1] ~= 0 then
        -- This index isn't available.
        client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, "The Avatar index chosen is not available.", true)
        return
    end

    local result, dna = isValidNetString(dnaString)

    if not result then
        client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, "Invalid Avatar DNA sent.", true)
        return
    end

    -- Create a new DistributedToon object
    local avatar = {
        -- The rest of the values are defined in the dc file.
        setName = {NumToColor[dna[1]] .. " " .. AnimalToSpecies[dna[2]]},
        setDISLid = {accountId},
        setDNAString = {dnaString},
        setPosIndex = {avPosition},
        setAccountName = {userTable.playToken},
        WishNameState = {"OPEN"},
    }

    client:createDatabaseObject("DistributedToon", avatar, DATABASE_OBJECT_TYPE_TOON, function (avatarId)
        if avatarId == 0 then
            client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, "The DistributedToon object was unable to be created.", false)
            return
        end

        userTable.avatars[avPosition + 1] = avatarId

        client:setDatabaseValues(accountId, "Account", {
            ACCOUNT_AV_SET = userTable.avatars,
        })

        client:writeServerEvent("avatar-created", "ToontownClient", string.format("%d|%d", accountId, avatarId))

        -- Prepare the create avatar response.
        local resp = datagram:new()
        resp:addUint16(CLIENT_CREATE_AVATAR_RESP)
        resp:addUint16(contextId)
        resp:addUint8(0) -- returnCode
        resp:addUint32(avatarId)

        -- Dispatch the response to the client.
        client:sendDatagram(resp)
    end)
end

function handleSetNamePattern(client, dgi)
    local avId = dgi:readUint32()

    client:getDatabaseValues(avId, "DistributedToon", {"WishNameState"}, function (doId, success, fields)
        if not success then
            client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, string.format("The DistributedToon object %d was unable to be queried.", avId), false)
            return
        end

        if fields.WishNameState[1] ~= "OPEN" then
            -- Only one name allowed!
            client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, string.format("The DistributedToon object %d is unable to be named.", avId), true)
            return
        end
    end)

    local p1 = dgi:readInt16()
    local f1 = dgi:readInt16()
    local p2 = dgi:readInt16()
    local f2 = dgi:readInt16()
    local p3 = dgi:readInt16()
    local f3 = dgi:readInt16()
    local p4 = dgi:readInt16()
    local f4 = dgi:readInt16()

    -- Construct a pattern.
    local pattern = {{p1, f1}, {p2, f2},
                     {p3, f3}, {p4, f4}}

    local parts = {}
    for _, pair in ipairs(pattern) do
        local p, f = pair[1], pair[2]
        local part = NAME_PATTERNS[p + 1]
        if part == nil then
            part = ""
        end

        if f then
            string.upperFirst(part)
        else
            string.lower(part)
        end

        table.insert(parts, part)
    end

    -- Merge 3&4 (the last name) as there should be no space.
    parts[3] = parts[3] .. table.remove(parts, 4)

    for i = #parts, 1, -1 do
        if parts[i] == "" then
            table.remove(parts, i)
        end
    end

    local name = table.concat(parts, " ")

    client:setDatabaseValues(avId, "DistributedToon", {
        WishNameState = {"LOCKED"},
        WishName = {""},
        setName = {name}
    })

    resp = datagram:new()
    resp:addUint16(CLIENT_SET_NAME_PATTERN_ANSWER)
    resp:addUint32(avId)
    resp:addUint8(0)

    client:sendDatagram(resp)
end

function checkIsAvInList(avatarId, avatarList)
    local isAvInList = false
    for _, avId in ipairs(avatarList) do
        if avatarId == avId then
            isAvInList = true
            break
        end
    end

    return isAvInList
end

function handleSetAvatar(client, dgi)
    local userTable = client:userTable()
    local accountId = userTable.accountId

    local avatarId = dgi:readUint32()

    if avatarId == 0 then
        clearAvatar(client)
        return
    end

    local isAvInList = checkIsAvInList(avatarId, userTable.avatars)
    if not isAvInList then
        client:sendDisconnect(CLIENT_DISCONNECT_GENERIC, string.format("Avatar %d not in list.", avatarId), true)
        return
    end

    userTable.avatarId = avatarId
    userTable.friendQueue = {}
    client:userTable(userTable)

    client:setChannel(accountId, avatarId)

    local setAccess = 1
    if userTable.isPaid then
        setAccess = 2
    end

    client:sendActivateObject(avatarId, "DistributedToon", {
        setAccess = {setAccess},
    })

    client:objectSetOwner(avatarId, true)

    -- Let the UberDOG know about our avatar usage.
    sendUsage(client, userTable.playToken, userTable.openChat, 0, avatarId, accountId, userTable.isPaid, false)

    -- Broadcast to our friends that we are coming online
    dg = datagram:new()
    client:addServerHeader(dg, CHANNEL_CLIENT_BROADCAST, TOONTOWNCLIENT_FRIEND_ONLINE)
    dg:addUint32(avatarId)
    dg:addBool(userTable.speedChatPlus)
    client:routeDatagram(dg)

    -- Set post removes in case we go offline.
    dg = datagram:new()
    client:addServerHeader(dg, CHANNEL_CLIENT_BROADCAST, TOONTOWNCLIENT_FRIEND_OFFLINE)
    dg:addUint32(avatarId)
    client:addPostRemove(dg)

    -- Let the UberDOG know about our avatar usage (going offline).
    sendUsage(client, userTable.playToken, userTable.openChat, avatarId, 0, accountId, userTable.isPaid, true)

    -- Store our SpeedChat+ state
    avatarSpeedChatPlusStates[avatarId] = userTable.speedChatPlus
end

function sendUsage(client, playToken, openChat, priorAvatar, newAvatar, accountId, isPaid, postRemove)
    -- Log avatar usage
    local playerName = playToken
    local playerNameApproved = 1
    local openChatEnabled = "NO"

    if openChat then
        openChatEnabled = "YES"
    end

    local createFriendsWithChat = "YES"
    local chatCodeCreation = "YES"

    local avatarId

    if priorAvatar ~= 0 then
        avatarId = priorAvatar
    else
        avatarId = newAvatar
    end

    local dg = datagram:new()
    dg:addServerHeader(CHANNEL_PUPPET_ACTION, avatarId, ACCOUNT_AVATAR_USAGE)

    dg:addUint32(priorAvatar) -- priorAvatar
    dg:addUint32(newAvatar) -- newAvatar
    dg:addUint16(0) -- newAvatarType
    dg:addUint32(accountId) -- accountId
    dg:addString(openChatEnabled) -- openChatEnabled
    dg:addString(createFriendsWithChat) -- createFriendsWithChat
    dg:addString(chatCodeCreation) -- chatCodeCreation

    if isPaid then
        dg:addString("FULL") -- piratesAccess
    else
        dg:addString("VELVET") -- piratesAccess
    end

    dg:addInt32(0) -- familyAccountId
    dg:addInt32(accountId) -- playerAccountId

    dg:addString(playerName) -- playerName
    dg:addInt8(playerNameApproved) -- playerNameApproved

    -- maxAvatars
    local maxAvatars

    if isPaid then
        maxAvatars = 6
    else
        maxAvatars = 1
    end

    dg:addInt32(maxAvatars) -- maxAvatars

    dg:addInt16(0) -- numFamilyMembers

    if postRemove then
        client:addPostRemove(dg)
    else
        client:routeDatagram(dg)
    end
end

function clearAvatar(client)
    local userTable = client:userTable()

    if userTable.avatarId == nil then
        return
    end

    client:removeSessionObject(userTable.avatarId)
    client:unsubscribePuppetChannel(userTable.avatarId, 1)

    dg = datagram:new()
    client:addServerHeader(dg, userTable.avatarId, STATESERVER_OBJECT_DELETE_RAM)
    dg:addUint32(userTable.avatarId)
    client:routeDatagram(dg)

    -- Tell our friends that we are going offline
    -- and clear the post remove set for it.
    dg = datagram:new()
    client:addServerHeader(dg, CHANNEL_CLIENT_BROADCAST, TOONTOWNCLIENT_FRIEND_OFFLINE)
    dg:addUint32(userTable.avatarId)
    client:routeDatagram(dg)

    client:clearPostRemoves()

    -- Undeclare all friends.
    client:undeclareAllObjects()

    avatarSpeedChatPlusStates[userTable.avatarId] = nil

    userTable.avatarId = nil
    userTable.friendsList = nil
    client:userTable(userTable)

    client:setChannel(userTable.accountId, 0)
end

function handleAddOwnership(client, doId, parent, zone, dc, dgi)
    local userTable = client:userTable()
    local accountId = userTable.accountId
    local avatarId = userTable.avatarId

    if doId ~= avatarId then
        client:warn(string.format("Got AddOwnership for object %d, our avatarId is %d", doId, avatarId))
        return
    end

    client:addSessionObject(doId)
    client:subscribePuppetChannel(avatarId, 1)

    -- Store name for SpeedChat Plus
    local name = dgi:readString()
    userTable.avatarName = name
    client:userTable(userTable)

    local remainder = dgi:readRemainder()

    client:writeServerEvent("selected-avatar", "ToontownClient", string.format("%d|%d", accountId, avatarId))

    local resp = datagram:new()
    resp:addUint16(CLIENT_GET_AVATAR_DETAILS_RESP)
    resp:addUint32(doId) -- avatarId
    resp:addUint8(0) -- returnCode
    resp:addString(name) -- setName
    resp:addData(remainder)
    client:sendDatagram(resp)

    -- Update common chat flags:
    local dg = datagram:new()
    dg:addServerHeader(avatarId, avatarId, STATESERVER_OBJECT_UPDATE_FIELD)
    dg:addUint32(avatarId)
    client:packFieldToDatagram(dg, "DistributedToon", "setCommonChatFlags", {0}, true)
    client:routeDatagram(dg)

    -- Update whitelist chat flags:
    local dg = datagram:new()
    dg:addServerHeader(avatarId, avatarId, STATESERVER_OBJECT_UPDATE_FIELD)
    dg:addUint32(avatarId)
    if userTable.speedChatPlus then
        client:packFieldToDatagram(dg, "DistributedToon", "setWhitelistChatFlags", {1}, true)
    else
        client:packFieldToDatagram(dg, "DistributedToon", "setWhitelistChatFlags", {0}, true)
    end

    client:routeDatagram(dg)
end

function handleGetFriendList(client)
    local userTable = client:userTable()

    client:queryObjectFields(userTable.avatarId, "DistributedToon", {"setFriendsList"}, function (doId, success, fields)
        if not success then
            client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, string.format("An error has occurred when attempting to fetch your friends list. (doId: %d)", avatarId), false)
            return
        end

        userTable.friendsList = fields.setFriendsList[1]
        client:userTable(userTable)

        if #userTable.friendsList == 0 then
            -- Nothing to do.
            finishGetFriendsList(client, {})
            return
        end

        local avatarFields = {}
        local gotNumAvatars = 0
        local function queryAvatarResponse(doId, success, fields)
            if not success then
                client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, string.format("An error has occurred when attempting to fetch your friends list. (doId: %d)", doId), false)
                return
            end
            avatarFields[doId] = fields
            gotNumAvatars = gotNumAvatars + 1
            if gotNumAvatars == #userTable.friendsList then
                finishGetFriendsList(client, avatarFields)
                avatarFields = nil
            end

            if (userTable.friendQueue ~= nil) and (#userTable.friendQueue > 0) then
                for i, pair in ipairs(userTable.friendQueue) do
                    checkFriendOnline(client, pair)
                end
            end
            userTable.friendQueue = nil
            client:userTable(userTable)
        end

        for _, v in ipairs(userTable.friendsList) do
            client:getDatabaseValues(v[1], "DistributedToon", {"setName", "setDNAString", "setPetId"}, queryAvatarResponse)
        end
    end)
end

function finishGetFriendsList(client, avatarFields)
    local userTable = client:userTable()

    local resp = datagram:new()
    resp:addUint16(CLIENT_GET_FRIEND_LIST_RESP)
    resp:addUint8(0) -- errorCode
    resp:addUint16(#userTable.friendsList) -- count
    for _, v in ipairs(userTable.friendsList) do

        -- Declare the object's existance so they can teleport.
        client:declareObject(v[1], "DistributedToon")

        -- Check if this avatar is online
        local dg = datagram:new()
        client:addServerHeaderWithAvatarId(dg, v[1], TOONTOWNCLIENT_CHECK_ONLINE_FRIENDS)
        dg:addUint32(userTable.avatarId)
        client:routeDatagram(dg)

        local fields = avatarFields[v[1]]
        resp:addUint32(v[1]) -- doId
        resp:addString(fields.setName[1]) -- name
        resp:addString(fields.setDNAString[1]) -- dna
        resp:addUint32(fields.setPetId[1]) -- petId
    end
    client:sendDatagram(resp)
end

function handleFriendOnline(client, dgi)
    local userTable = client:userTable()
    local friendId = dgi:readUint32()
    local speedChatPlus = dgi:readBool()

    if userTable.avatarId == nil then
        return
    end

    if friendId == userTable.avatarId then
        return
    end

    if userTable.friendsList == nil then
        -- Have not gotten our friends list yet.
        -- This will be resolved later by the queue
        return
    end

    for i, v in ipairs(userTable.friendsList) do
        if v[1] == friendId then
            -- Send a CLIENT_FRIEND_ONLINE message.
            local dg = datagram:new()
            dg:addUint16(CLIENT_FRIEND_ONLINE)
            dg:addUint32(friendId) -- doId
            dg:addUint8(v[2]) -- commonChatFlags
            if speedChatPlus then
                dg:addBool(speedChatPlus) -- whitelistChatFlags
            end

            client:sendDatagram(dg)
            break
        end
    end
end

function handleFriendOffline(client, dgi)
    local userTable = client:userTable()
    local friendId = dgi:readUint32()

    if userTable.avatarId == nil then
        return
    end

    if friendId == userTable.avatarId then
        return
    end

    if userTable.friendsList == nil then
        client:warn("handleFriendOffline: TODO: No friends list yet.")
        -- Have not gotten our friends list yet.
        -- TODO: Put the friendId in a queue table and
        -- wait until we have gotten the friends list
        -- before doing the check.
        return
    end

    for i, v in ipairs(userTable.friendsList) do
        if v[1] == friendId then
            -- Send a CLIENT_FRIEND_OFFLINE message.
            local dg = datagram:new()
            dg:addUint16(CLIENT_FRIEND_OFFLINE)
            dg:addUint32(friendId) -- doId
            client:sendDatagram(dg)
            break
        end
    end
end

function handleCheckFriendOnline(client, dgi)
    local userTable = client:userTable()
    local friendId = dgi:readUint32()

    if userTable.avatarId == nil then
        -- Not logged in yet.
        return
    end

    if userTable.friendsList == nil then
        client:warn("handleCheckFriendOnline: No friends list yet.")
        -- Put the friendId in a queue table and
        -- wait until we have gotten the friends list
        -- before doing the check.
        table.insert(userTable.friendQueue, friendId)
        return
    end

    checkFriendOnline(client, friendId)
end

function checkFriendOnline(client, friendId)
    local userTable = client:userTable()

    for i, v in ipairs(userTable.friendsList) do
        if v[1] == friendId then
            local dg = datagram:new()
            client:addServerHeaderWithAvatarId(dg, friendId, TOONTOWNCLIENT_FRIEND_ONLINE)
            dg:addUint32(userTable.avatarId)
            dg:addBool(userTable.speedChatPlus)
            client:routeDatagram(dg)
            break
        end
    end
end

function handleMakeFriend(client, dgi)
    local userTable = client:userTable()
    local friendId = dgi:readUint32()
    local flag = dgi:readUint8()

    if userTable.friendsList == nil then
        client:warn("handleMakeFriend: No friends list")
        return
    end

    local addNewFriend = true
    for i, v in ipairs(userTable.friendsList) do
        if v[1] == friendId then
            userTable.friendsList[i][2] = flag
            addNewFriend = false
            break
        end
    end

    if addNewFriend then
        table.insert(userTable.friendsList, {friendId, flag})
    end

    client:userTable(userTable)

    -- Declare the object's existance so they can teleport.
    client:declareObject(friendId, "DistributedToon")

    client:writeServerEvent("made-friends", "ToontownClient", string.format("%d|%d", userTable.avatarId, friendId))

    -- Check if the friend is online (in case someone redeems a
    -- code while they're offline)
    local dg = datagram:new()
    client:addServerHeaderWithAvatarId(dg, friendId, TOONTOWNCLIENT_CHECK_ONLINE_FRIENDS)
    dg:addUint32(userTable.avatarId)
    client:routeDatagram(dg)
end

function handleClientRemoveFriend(client, friendId)
    local userTable = client:userTable()
    if userTable.friendsList == nil then
        client:warn("handleClientRemoveFriend: No friends list")
        return
    end

    for i, v in ipairs(userTable.friendsList) do
        if v[1] == friendId then
            -- Remove from our friends list.
            userTable.friendsList[i] = nil

            -- Undeclare the object
            client:undeclareObject(friendId)

            -- Update the object itself
            local dg = datagram:new()
            dg:addServerHeader(userTable.avatarId, 0, STATESERVER_OBJECT_UPDATE_FIELD)
            dg:addUint32(userTable.avatarId)
            client:packFieldToDatagram(dg, "DistributedToon", "setFriendsList", {userTable.friendsList}, true)
            client:routeDatagram(dg)

            client:writeServerEvent("removed-friend", "ToontownClient", string.format("%d|%d", userTable.avatarId, friendId))

            -- Update the other friend's list as well.
            local function queryFriendsListResponse(doId, success, fields)
                if not success then
                    client:error(string.format("ToontownClient: handleClientRemoveFriend: Unable to get friends list for friendId: %d", friendId))
                    return
                end
                if fields.setFriendsList ~= nil then
                    for i, v in ipairs(fields.setFriendsList[1]) do
                        if v[1] == userTable.avatarId then
                            fields.setFriendsList[1][i] = nil

                            -- Update the object itself
                            local dg = datagram:new()
                            dg:addServerHeader(friendId, 0, STATESERVER_OBJECT_UPDATE_FIELD)
                            dg:addUint32(friendId)
                            client:packFieldToDatagram(dg, "DistributedToon", "setFriendsList", fields.setFriendsList, true)
                            client:routeDatagram(dg)
                            return
                        end
                    end
                end
            end
            client:getDatabaseValues(friendId, "DistributedToon", {"setFriendsList"}, queryFriendsListResponse)
            return
        end
    end
    client:error(string.format("handleClientRemoveFriend: friend %d not found!", friendId))
end

function handleGetAvatarDetails(client, dgi, className, responseMsg)
    local doId = dgi:readUint32()

    local function queryAvatarResponse(doId, success, fields)
        resp = datagram:new()
        resp:addUint16(responseMsg)
        resp:addUint32(doId)

        if not success then
            client:error(string.format("handleGetAvatarDetails: Unable to get avatar: %d", doId))
            resp:addUint8(1) -- error
            client:sendDatagram(resp)
            return
        end

        resp:addUint8(0) -- error
        for _, field in ipairs(fields) do
            local name = field[1]
            local value = field[2]
            client:packFieldToDatagram(resp, className, name, value, false)
        end
        client:sendDatagram(resp)
    end
    client:getAllRequiredFromDatabase(doId, className, queryAvatarResponse)
end

function handleClientDeleteAvatar(client, dgi)
    local avatarId = dgi:readUint32()

    local userTable = client:userTable()

    local isAvInList = checkIsAvInList(avatarId, userTable.avatars)
    if not isAvInList then
        client:sendDisconnect(CLIENT_DISCONNECT_GENERIC, string.format("Avatar %d not in list.", avatarId), true)
        return
    end

    client:getDatabaseValues(userTable.accountId, "Account", {"ACCOUNT_AV_SET_DEL", "HOUSE_ID_SET"}, function (doId, success, fields)
        if not success then
            client:sendDisconnect(CLIENT_DISCONNECT_ACCOUNT_ERROR, "The Account object was unable to be queried.", true)
            return
        end

        local index = table.index(userTable.avatars, avatarId)

        -- Remove avatar from list
        userTable.avatars[index] = 0

        print(inspect(fields))

        -- Add avatar to deleted avatar list as well
        if table.contains(fields, "ACCOUNT_AV_SET_DEL") then
            table.insert(fields.ACCOUNT_AV_SET_DEL, {avatarId, os.time()})
        else
            fields.ACCOUNT_AV_SET_DEL = {{avatarId, os.time()}}
        end

        -- Reset house. (EstateAI will take care of setSlotToonId and setSlotItems)
        if table.contains(fields, "HOUSE_ID_SET") then
            fields.HOUSE_ID_SET[index] = 0
        else
            fields.HOUSE_ID_SET = {0, 0, 0, 0, 0, 0}
        end

        client:setDatabaseValues(userTable.accountId, "Account", {
            ACCOUNT_AV_SET = userTable.avatars,
            ACCOUNT_AV_SET_DEL = fields.ACCOUNT_AV_SET_DEL,
            HOUSE_ID_SET = fields.HOUSE_ID_SET
        })

        client:userTable(userTable)

        client:writeServerEvent("deleted-avatar", "ToontownClient", string.format("%d", avatarId))

        client:getDatabaseValues(avatarId, "DistributedToon", {"setFriendsList"}, function (doId, success, fields)
            if not success then
                client:warn(string.format("handleClientDeleteAvatar: queryAvatarResponse: Avatar %d not found"))
                -- Send avatar deletion response
                handleGetAvatars(client, true)
                return
            end

            local friendsList = fields.setFriendsList[1]

            local function queryFriendResponse(friendId, success, friendFields)
                if not success then
                    client:error(string.format("handleClientDeleteAvatar: Unable to get friends list for friendId: %d", friendId))
                    return
                end

                if friendFields.setFriendsList ~= nil then
                    for i, v in ipairs(friendFields.setFriendsList[1]) do
                        if v[1] == avatarId then
                            friendFields.setFriendsList[1][i] = nil

                            -- Update the object itself
                            local dg = datagram:new()
                            dg:addServerHeader(friendId, 0, STATESERVER_OBJECT_UPDATE_FIELD)
                            dg:addUint32(friendId)
                            client:packFieldToDatagram(dg, "DistributedToon", "setFriendsList", friendFields.setFriendsList, true)
                            client:routeDatagram(dg)
                            return
                        end
                    end
                end
            end

            -- Fetch every friend and delete the newly-deleted avatar
            -- out of their friends lists.
            for i, pair in ipairs(friendsList) do
                local friendId = pair[1]
                client:getDatabaseValues(friendId, "DistributedToon", {"setFriendsList"}, queryFriendResponse)
            end

            -- Clear out their friends list in case someone wants
            -- them restored.
            client:setDatabaseValues(avatarId, "DistributedToon", {
                setFriendsList = {{}}
            })

            -- Send avatar deletion response
            handleGetAvatars(client, true)
        end)
    end)
end

function filterWhitelist(message, filterOverride)
    local modifications = {}
    local wordsToSub = {}
    local offset = 0

    if filterOverride then
        local cleanMessage = "*"
        table.insert(modifications, {0, 0})
        return cleanMessage, modifications
    end

    local function stripLeadingAndTrailingPunctuation(word, reversed)
        -- Disney just stripped punctuation from the start and end of the word. This allows words with punctuation to be in the whitelist.
        local pattern = "[.,?!]+"
        local strippedWord = word
        local matchStart, matchEnd = string.find(strippedWord, pattern)

        -- Strip leading characters.
        if matchStart == 1 then
            strippedWord = string.sub(strippedWord, matchEnd + 1)
        end

        -- We will reverse the word and call ourself again if we haven't already, to make checking for trailing characters easier.
        local reversedWord = string.reverse(strippedWord)

        if not reversed then
            return stripLeadingAndTrailingPunctuation(reversedWord, true)
        end

        -- Return the reversed word. This will actually be the normal word since we only get here in the reversed call.
        return reversedWord
    end

    local function isWordOnWhitelist(word)
        local wordToFind = string.lower(word)

        -- If the word is already on the whitelist, we can return immediately.
        if WHITELIST[wordToFind] then
            return true
        end

        wordToFind = stripLeadingAndTrailingPunctuation(wordToFind, false)

        -- Now return whether the word is in the whitelist.
        return WHITELIST[wordToFind]
    end

    -- Match any character except spaces.
    for word in string.gmatch(message, "[^%s]*") do
        if filterOverride == true or word ~= "" and isWordOnWhitelist(word) ~= true then
            table.insert(modifications, {offset, offset + string.len(word) - 1})
            table.insert(wordsToSub, word)
        end
        if word ~= "" then
            offset = offset + string.len(word) + 1
        end
    end
    local cleanMessage = message
    for _, modification in ipairs(modifications) do
        local length = modification[2] - modification[1] + 1
        cleanMessage = string.sub(cleanMessage, 0, modification[1]) .. string.rep("*", length) .. string.sub(cleanMessage, modification[1] + 1 + length)
    end

    return cleanMessage, modifications
end

-- setTalk from client
function handleClientDistributedToon_setTalk(client, doId, fieldId, data)
    -- The data is safe to use, as the ranges has already been
    -- verified by the server prior to calling this function.

    local userTable = client:userTable()
    local accountId = userTable.accountId
    local avatarId = userTable.avatarId
    local avatarName = userTable.avatarName

    -- All other data are blank values, except for chat.
    local message = data[4] --chat

    -- Log it for moderation purposes.
    local cleanMessage, _ = filterWhitelist(message, false)
    client:writeServerEvent("chat-message", "ToontownClient", string.format("%d|%d|%s|%s", accountId, avatarId, message, cleanMessage))

    local dg = datagram:new()
    -- We set the sender field to the doId instead of our channel to make sure
    -- we can receive the broadcast.
    dg:addServerHeader(doId, doId, STATESERVER_OBJECT_UPDATE_FIELD)
    dg:addUint32(doId)
    client:packFieldToDatagram(dg, "DistributedToon", "setTalk", {avatarId, accountId, avatarName, message, {}, 0}, true)
    client:routeDatagram(dg)
end

-- setTalk from server
function handleDistributedToon_setTalk(client, doId, fieldId, data)
    -- The data is safe to use, as the ranges has already been
    -- verified by the server prior to calling this function.

    local userTable = client:userTable()

    local avatarId = data[1]
    local accountId = data[2]
    local avatarName = data[3]
    local message = data[4]
    -- The rest are intentionally left blank.
    local modifications = {}

    local shouldFilterMessage = true
    local notSecretFriends = true
    if userTable.friendsList ~= nil then
        if avatarId == userTable.avatarId then
            -- That's us.  Don't filter from whitelist
            -- if one of our friends is a true friend
            for i, v in ipairs(userTable.friendsList) do
                if userTable.friendsList[i][2] == 1 then
                    shouldFilterMessage = false
                    notSecretFriends = false
                    break
                end
            end
        else
            -- That's a different person.  Check if that person
            -- is a true friend:
            for i, v in ipairs(userTable.friendsList) do
                if userTable.friendsList[i][1] == avatarId and userTable.friendsList[i][2] == 1 then
                    shouldFilterMessage = false
                    notSecretFriends = false
                    break
                end
            end
        end
    end

    -- Special cases
    local filterOverride = true

    -- sender, receiver
    if (avatarSpeedChatPlusStates[avatarId] and userTable.speedChatPlus) or (notSecretFriends == false) then
        filterOverride = false
    end

    if shouldFilterMessage then
        message, modifications = filterWhitelist(message, filterOverride)
    end

    local dg = datagram:new()
    dg:addUint16(CLIENT_OBJECT_UPDATE_FIELD)
    dg:addUint32(doId)
    client:packFieldToDatagram(dg, "DistributedToon", "setTalk", {avatarId, accountId, avatarName, message, modifications, 0}, true)
    client:sendDatagram(dg)
end

function handleClientDistributedToon_setTalkWhisper(client, doId, fieldId, data)
    -- The data is safe to use, as the ranges has already been
    -- verified by the server prior to calling this function.

    local userTable = client:userTable()
    local accountId = userTable.accountId
    local avatarId = userTable.avatarId
    local avatarName = userTable.avatarName

    -- All other data are blank values, except for chat.
    local message = data[4] --chat

    if message == "" then
        return
    end

    local cleanMessage, modifications = filterWhitelist(message)
    -- Check friends list if what we're sending this too is a true friend:
    if userTable.friendsList ~= nil then
        for i, v in ipairs(userTable.friendsList) do
            if v[1] == doId and v[2] == 1 then
                -- Send unfiltered message
                cleanMessage, modifications = message, {}
            end
        end
    end

     -- Log it for moderation purposes.
     client:writeServerEvent("chat-message-whisper", "ToontownClient", string.format("%d|%d|%s|%s", avatarId, doId, message, cleanMessage))

    local dg = datagram:new()
    -- We set the sender field to the doId instead of our channel to make sure
    -- we can receive the broadcast.
    dg:addServerHeader(doId, doId, STATESERVER_OBJECT_UPDATE_FIELD)
    dg:addUint32(doId)
    client:packFieldToDatagram(dg, "DistributedToon", "setTalkWhisper", {avatarId, accountId, avatarName, cleanMessage, modifications, 0}, true)
    client:routeDatagram(dg)
end

-- sendMessage from client
function handleClientCentralLogger_sendMessage(client, doId, fieldId, data)
    -- The data is safe to use, as the ranges has already been
    -- verified by the server prior to calling this function.
    local category = data[1]
    local eventString = data[2]
    local targetDISLId = data[3]
    local targetAvId = data[4]

    local toLog = eventString .. "|" .. string.format("%d", targetDISLId) .. "|" .. string.format("%d", targetAvId)
    client:writeServerEvent(category, "CentralLogger", toLog)
end

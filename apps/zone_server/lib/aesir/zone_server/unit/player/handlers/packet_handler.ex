defmodule Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler do
  @moduledoc """
  Routes decoded inbound protobuf messages to their feature handlers.

  Pure routing table: every `handle_message/2` clause delegates to a handler
  module inline (the router already runs inside the player session, the single
  writer), so per-packet ordering is strict. Feature logic lives in the sibling
  `Handlers.*` modules; outbound wire builders live in
  `Unit.Player.InventoryView` and friends.
  """

  require Logger

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.CardComposeRequest
  alias Aesir.Net.CartMountRequest
  alias Aesir.Net.ChatSend
  alias Aesir.Net.DoridoriRequest
  alias Aesir.Net.EmoteRequest
  alias Aesir.Net.EquipItem
  alias Aesir.Net.GmCommand
  alias Aesir.Net.GroundSkillCast
  alias Aesir.Net.GuildAllianceBreakRequest
  alias Aesir.Net.GuildAllianceRequest
  alias Aesir.Net.GuildAllianceResponse
  alias Aesir.Net.GuildAntagonistRemoveRequest
  alias Aesir.Net.GuildAntagonistRequest
  alias Aesir.Net.GuildCreateRequest
  alias Aesir.Net.GuildEmblemRequest
  alias Aesir.Net.GuildEmblemUploadRequest
  alias Aesir.Net.GuildExpelRequest
  alias Aesir.Net.GuildInviteRequest
  alias Aesir.Net.GuildInviteResponse
  alias Aesir.Net.GuildLeaveRequest
  alias Aesir.Net.GuildMemberPositionRequest
  alias Aesir.Net.GuildNoticeEditRequest
  alias Aesir.Net.GuildPositionEditRequest
  alias Aesir.Net.GuildSkillUpRequest
  alias Aesir.Net.HomunculusRequest
  alias Aesir.Net.LearnSkill
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.MemoRequest
  alias Aesir.Net.MountRequest
  alias Aesir.Net.MoveFromCartRequest
  alias Aesir.Net.MoveRequest
  alias Aesir.Net.MoveStop
  alias Aesir.Net.MoveToCartRequest
  alias Aesir.Net.NameRequest
  alias Aesir.Net.NavigationCancel
  alias Aesir.Net.NavigationCoordinate
  alias Aesir.Net.NavigationRequest
  alias Aesir.Net.NpcBuyRequest
  alias Aesir.Net.NpcInteract
  alias Aesir.Net.NpcSellRequest
  alias Aesir.Net.NpcShopClose
  alias Aesir.Net.NpcTalk
  alias Aesir.Net.PartyCreateRequest
  alias Aesir.Net.PartyInviteRequest
  alias Aesir.Net.PartyInviteResponse
  alias Aesir.Net.PartyKickRequest
  alias Aesir.Net.PartyLeaderRequest
  alias Aesir.Net.PartyLeaveRequest
  alias Aesir.Net.PartyOptionsRequest
  alias Aesir.Net.PetRequest
  alias Aesir.Net.PickupItemRequest
  alias Aesir.Net.QuestActiveRequest
  alias Aesir.Net.RankingRequest
  alias Aesir.Net.Respawn
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillMenuReply
  alias Aesir.Net.SkillTextInputReply
  alias Aesir.Net.StatUp
  alias Aesir.Net.StorageCloseRequest
  alias Aesir.Net.StorageDepositRequest
  alias Aesir.Net.StorageWithdrawRequest
  alias Aesir.Net.TradeAddItem
  alias Aesir.Net.TradeCancel
  alias Aesir.Net.TradeConfirm
  alias Aesir.Net.TradeLock
  alias Aesir.Net.TradeRemoveItem
  alias Aesir.Net.TradeRequest
  alias Aesir.Net.TradeResponse
  alias Aesir.Net.TradeSetZeny
  alias Aesir.Net.UnequipItem
  alias Aesir.Net.UseItem
  alias Aesir.Net.VendingCloseRequest
  alias Aesir.Net.VendingListRequest
  alias Aesir.Net.VendingOpenRequest
  alias Aesir.Net.VendingPurchaseRequest
  alias Aesir.Net.WaitingRoomChangeOwnerRequest
  alias Aesir.Net.WaitingRoomChangeStatusRequest
  alias Aesir.Net.WaitingRoomChatRequest
  alias Aesir.Net.WaitingRoomCreateRequest
  alias Aesir.Net.WaitingRoomJoinRequest
  alias Aesir.Net.WaitingRoomKickRequest
  alias Aesir.Net.WaitingRoomLeaveRequest
  alias Aesir.ZoneServer.Gm.Dispatcher, as: GmDispatcher
  alias Aesir.ZoneServer.Mmo.Skills.Novice.NvBasic
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler, as: HomunculusCommandHandler
  alias Aesir.ZoneServer.Unit.Pet.Handlers.CommandHandler, as: PetCommandHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.CardHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.CartHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ChatHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EmoteHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FameHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildStorageHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ItemHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MapLoadHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MemoHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MountHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NameHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NaturalHealHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NavigationHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcShopHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PickupHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.QuestHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillTextInputHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatAllocationHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StorageHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.TradeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WaitingRoomHandler
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defguardp trading?(state) when state.trade != nil

  defguardp in_room?(state)
            when is_struct(state.game_state, PlayerState) and
                   state.game_state.waiting_room != nil

  defguardp vending_locked?(state)
            when state.vending_setup != nil or state.game_state.vending_shop != nil

  # A vending stall or its preparation drops walking, attacking, item pickup and
  # trade requests (the attack clause is separate below). Cart transfers are
  # refused by `CartHandler` and ground skills by `SkillRequest`.
  @vending_frozen [MoveRequest, NavigationRequest, PickupItemRequest, TradeRequest]

  # Chat-room members cannot walk, pick up items, or attack (the move and
  # attack clauses are separate below); sitting, trading, and room operations
  # still work. Skill, item use and equip requests settle the chat
  # room and a trade themselves.
  @room_frozen [PickupItemRequest]

  @trade_frozen [
    MoveRequest,
    ActionRequest,
    CardComposeRequest,
    PickupItemRequest,
    StorageDepositRequest,
    StorageWithdrawRequest,
    VendingOpenRequest,
    VendingPurchaseRequest,
    NpcTalk,
    TradeRequest
  ]

  @doc """
  Processes a decoded protobuf message routed to the player session.

  Per-feature struct clauses delegate to their handler modules; everything
  else falls to a logging catch-all. Until the player acknowledges its map
  load, only that acknowledgement is processed.
  """
  def handle_message(message, state)

  def handle_message(message, %{game_state: %PlayerState{pending_map_load: load}} = state)
      when not is_nil(load) and not is_struct(message, MapLoaded) do
    {:noreply, state}
  end

  def handle_message(message, state)
      when is_struct(message) and message.__struct__ in @trade_frozen and trading?(state) do
    {:noreply, state}
  end

  def handle_message(message, state)
      when is_struct(message) and message.__struct__ in @vending_frozen and vending_locked?(state) do
    {:noreply, state}
  end

  def handle_message(%ActionRequest{action: action}, state)
      when action in [0, 7] and vending_locked?(state) do
    {:noreply, state}
  end

  def handle_message(%MoveRequest{}, state) when in_room?(state) do
    %PlayerState{character_id: id, x: x, y: y} = state.game_state
    MessageRouter.send_to(state.connection_pid, %MoveStop{gid: id, x: x, y: y})
    {:noreply, state}
  end

  def handle_message(%ActionRequest{action: action}, state)
      when action in [0, 7] and in_room?(state) do
    Logger.debug("Dropping attack request from a chat-room member")
    {:noreply, state}
  end

  def handle_message(message, state)
      when is_struct(message) and message.__struct__ in @room_frozen and in_room?(state) do
    Logger.debug("Dropping #{inspect(message.__struct__)} from a chat-room member")
    {:noreply, state}
  end

  def handle_message(%RankingRequest{} = request, state) do
    FameHandler.handle_request(request, state)
  end

  def handle_message(%DoridoriRequest{}, state), do: NaturalHealHandler.handle_doridori(state)

  def handle_message(%HomunculusRequest{} = request, state) do
    HomunculusCommandHandler.request(request, state)
  end

  def handle_message(%PetRequest{} = request, state) do
    PetCommandHandler.request(request, state)
  end

  # QuestActiveRequest - Player shelves or resumes a quest (CZ_ACTIVE_QUEST).
  def handle_message(%QuestActiveRequest{} = request, state) do
    QuestHandler.handle_active_request(request, state)
  end

  def handle_message(
        %NavigationRequest{target: {:coord, %NavigationCoordinate{} = coordinate}} = request,
        state
      ) do
    start_navigation(state, {:coord, coordinate.map, coordinate.x, coordinate.y}, request)
  end

  def handle_message(%NavigationRequest{target: {:map, map_name}} = request, state) do
    start_navigation(state, {:map, map_name}, request)
  end

  def handle_message(%NavigationRequest{target: {:npc, npc_name}} = request, state) do
    start_navigation(state, {:npc, npc_name}, request)
  end

  def handle_message(%NavigationRequest{target: {:monster, monster_id}} = request, state) do
    start_navigation(state, {:monster, monster_id}, request)
  end

  def handle_message(%NavigationCancel{}, state) do
    NavigationHandler.cancel(state, :cancelled)
  end

  # MapLoaded - Player finished loading map (protobuf analogue of CZ_NOTIFY_ACTORINIT)
  def handle_message(%MapLoaded{}, state) do
    MapLoadHandler.handle_map_loaded(state)
  end

  # MoveRequest - Player movement request (protobuf analogue of CZ_REQUEST_MOVE 0x035F)
  def handle_message(%MoveRequest{dest_x: dest_x, dest_y: dest_y}, state) do
    state
    |> Invincibility.end_on_request(:walk)
    |> MovementHandler.handle_walk_request(dest_x, dest_y)
  end

  # ActionRequest - Player action request (protobuf analogue of CZ_REQUEST_ACT 0x0437)
  #
  # NV_BASIC gates (bypassed by SU_BASIC_SKILL >= 1, which is not yet
  # implemented):
  #   - sit/stand    >= 3  -- implemented below
  #   - emotion      >= 2  -- NOTE: no emotion handler yet
  #   - chat room    >= 4  -- enforced in WaitingRoomHandler.create/5
  #   - party create >= 7  -- NOTE: no party handler yet
  def handle_message(%ActionRequest{target_id: target_id, action: action}, state)
      when action in [0, 7] do
    state
    |> Invincibility.end_on_request(:attack)
    |> CombatActionHandler.handle_attack_request(target_id, action)
  end

  # Death is refreshed first. Statuses that forbid interaction otherwise drop
  # the posture request before it stops a walk.
  def handle_message(%ActionRequest{action: action} = request, state) when action in [2, 3] do
    with :ok <- EquipmentHandler.check_alive(state),
         false <-
           StatusInterpreter.has_active_flag?(
             :player,
             state.game_state.character_id,
             :no_interact
           ) do
      handle_posture_request(request, state)
    else
      _refused -> {:noreply, state}
    end
  end

  def handle_message(%ActionRequest{action: action}, state) do
    Logger.warning("Unknown action type in ActionRequest: #{action}")
    {:noreply, state}
  end

  # A pending item skill uses the exact client-selected target and its restricted
  # requirement recipe, even when the id has an ordinary skill-specific route.
  def handle_message(
        %SkillCast{skill_id: skill_id, level: level, target_id: target_id},
        %{pending_item_skill: %{skill_id: skill_id}} = state
      ) do
    SkillHandler.handle_use_skill(state, skill_id, level, target_id)
  end

  # SkillCast - Player casts a targeted skill (protobuf analogue of CZ_USE_SKILL 0x0113)
  def handle_message(%SkillCast{skill_id: 231, level: level, target_id: target_id}, state) do
    SkillHandler.handle_use_skill(state, 231, level, potion_pitcher_target(target_id))
  end

  def handle_message(%SkillCast{skill_id: skill_id, level: level, target_id: target_id}, state) do
    SkillHandler.handle_use_skill(state, skill_id, level, target_id)
  end

  # GroundSkillCast - Player casts a ground-targeted skill (protobuf analogue of
  # CZ_USE_SKILL_TOGROUND 0x0AF4)
  def handle_message(%GroundSkillCast{skill_id: skill_id, level: level, x: x, y: y}, state) do
    SkillHandler.handle_use_skill_ground(state, skill_id, level, x, y)
  end

  # SkillTextInputReply - response to a capability-gated staged skill cast.
  def handle_message(%SkillTextInputReply{} = message, state) do
    SkillTextInputHandler.handle_reply(message, state)
  end

  def handle_message(%MemoRequest{}, state), do: MemoHandler.handle_request(state)

  # LearnSkill - Player spends a skill point to learn/raise a skill (protobuf
  # analogue of CZ_UPGRADE_SKILLLEVEL 0x0112)
  def handle_message(%LearnSkill{skill_id: skill_id}, state) do
    SkillLearningHandler.handle_learn_skill(skill_id, state)
  end

  # EquipItem - Player equips an item (protobuf analogue of CZ_REQ_WEAR_EQUIP 0x0998).
  # `index` is the client index (server index + 2); the router subtracts the offset.
  def handle_message(%EquipItem{index: index, position: position}, state) do
    EquipmentHandler.handle_client_equip(PlayerState.server_index(index), position, state)
  end

  # UnequipItem - Player unequips an item (protobuf analogue of CZ_REQ_TAKEOFF_EQUIP 0x00AB).
  def handle_message(%UnequipItem{index: index}, state) do
    EquipmentHandler.handle_client_unequip(PlayerState.server_index(index), state)
  end

  # UseItem - Player uses a consumable (protobuf analogue of CZ_USE_ITEM 0x0439).
  # `index` is the client index (server index + 2); the handler subtracts the offset.
  def handle_message(%UseItem{index: index}, state) do
    case EquipmentHandler.check_alive(state) do
      :ok -> ItemHandler.handle_use_item(index, state)
      :refused -> {:noreply, state}
    end
  end

  def handle_message(%CardComposeRequest{} = request, state) do
    CardHandler.handle_compose(request, state)
  end

  # CartMountRequest - Player mounts (true) or unmounts (false) the pushcart.
  def handle_message(%CartMountRequest{mount: true}, state) do
    CartHandler.mount(state)
  end

  def handle_message(%CartMountRequest{mount: false}, state) do
    CartHandler.unmount(state)
  end

  # MountRequest - Player mounts (true) or dismounts (false) the Peco-Peco.
  def handle_message(%MountRequest{mount: true}, state) do
    MountHandler.mount(state)
  end

  def handle_message(%MountRequest{mount: false}, state) do
    MountHandler.dismount(state)
  end

  # MoveToCartRequest - Player moves an inventory item into the cart. `inventory_index`
  # is the client index (server index + 2); the handler subtracts the offset.
  def handle_message(%MoveToCartRequest{inventory_index: index, amount: amount}, state) do
    CartHandler.move_to_cart(index, amount, state)
  end

  # MoveFromCartRequest - Player moves a cart item back into the inventory.
  # `cart_index` is the client index (server index + 2); the handler subtracts the offset.
  def handle_message(%MoveFromCartRequest{cart_index: index, amount: amount}, state) do
    CartHandler.move_to_inventory(index, amount, state)
  end

  # StorageDepositRequest - Player moves an inventory item into the selected storage.
  # `inventory_index` is the client index (server index + 2); the handler subtracts the offset.
  def handle_message(
        %StorageDepositRequest{
          kind: :STORAGE_KIND_PERSONAL,
          inventory_index: index,
          amount: amount
        },
        state
      ) do
    StorageHandler.deposit(index, amount, state)
  end

  def handle_message(
        %StorageDepositRequest{
          kind: :STORAGE_KIND_GUILD,
          inventory_index: index,
          amount: amount
        },
        state
      ) do
    GuildStorageHandler.deposit(index, amount, state)
  end

  # StorageWithdrawRequest - Player moves a storage item back into the inventory.
  # `storage_index` is the client index (server index + 2); the handler subtracts the offset.
  def handle_message(
        %StorageWithdrawRequest{
          kind: :STORAGE_KIND_PERSONAL,
          storage_index: index,
          amount: amount
        },
        state
      ) do
    StorageHandler.withdraw(index, amount, state)
  end

  def handle_message(
        %StorageWithdrawRequest{
          kind: :STORAGE_KIND_GUILD,
          storage_index: index,
          amount: amount
        },
        state
      ) do
    GuildStorageHandler.withdraw(index, amount, state)
  end

  # StorageCloseRequest - Player closes the selected storage window.
  def handle_message(%StorageCloseRequest{kind: :STORAGE_KIND_PERSONAL}, state) do
    StorageHandler.close(state)
  end

  def handle_message(%StorageCloseRequest{kind: :STORAGE_KIND_GUILD}, state) do
    GuildStorageHandler.close(state)
  end

  # Submission consumes the paid setup grant; the skill use already handled
  # its cost and invincibility before the editor was offered.
  def handle_message(%VendingOpenRequest{} = request, state) do
    VendingHandler.handle_open(state, request)
  end

  # VendingCloseRequest - Merchant closes its own vending shop.
  def handle_message(%VendingCloseRequest{} = request, state) do
    VendingHandler.handle_close(state, request)
  end

  # VendingListRequest - Player browses a nearby vendor's shop; the session reads
  # the live shop from the registry and replies with a `VendingList`.
  def handle_message(%VendingListRequest{} = request, state) do
    VendingHandler.handle_list(state, request)
  end

  # VendingPurchaseRequest - Buyer checks out a quoted basket from one shop and
  # always receives a correlated `VendingPurchaseResult`.
  def handle_message(%VendingPurchaseRequest{} = request, state) do
    VendingHandler.handle_purchase_request(state, request)
  end

  # PickupItemRequest - Player requests to pick up a ground item by its ground id.
  def handle_message(%PickupItemRequest{ground_id: ground_id}, state) do
    PickupHandler.handle_pickup(ground_id, state)
  end

  # StatUp - Player spends status points to raise a stat (protobuf analogue of
  # CZ_STATUS_CHANGE 0x00BB).
  def handle_message(%StatUp{stat_id: stat_id, amount: amount}, state) do
    StatAllocationHandler.handle_status_up(stat_id, amount, state)
  end

  # Respawn - Death-menu response: respawn or return to char select (protobuf
  # analogue of CZ_RESTART 0x00B2).
  def handle_message(%Respawn{type: type}, state) do
    HealthHandler.handle_restart(type, state)
  end

  # ChatSend - Player says something on a chat channel.
  def handle_message(%ChatSend{} = msg, state) do
    ChatHandler.handle_chat(msg, state)
  end

  # GmCommand - Player runs a GM command line; the reply is a ChatNotice.
  def handle_message(%GmCommand{command: command}, state) do
    GmDispatcher.dispatch(command, %{
      game_state: state.game_state,
      connection_pid: state.connection_pid
    })

    {:noreply, state}
  end

  # EmoteRequest - Player fires an emote bubble (protobuf analogue of
  # CZ_REQ_EMOTION 0x00BF).
  def handle_message(%EmoteRequest{type: type}, state) do
    EmoteHandler.handle_emote(type, state)
  end

  # NameRequest - Client requests an entity's name (protobuf analogue of
  # CZ_REQNAME2 0x0368).
  def handle_message(%NameRequest{entity_id: entity_id}, state) do
    NameHandler.handle_name_request(entity_id, state)
  end

  def handle_message(%TradeRequest{} = msg, state) do
    TradeHandler.handle_trade_request(state, msg)
  end

  def handle_message(%TradeResponse{} = msg, state) do
    TradeHandler.handle_trade_response(state, msg)
  end

  def handle_message(%TradeAddItem{index: index, amount: amount}, state) do
    TradeHandler.handle_add_item(state, index, amount)
  end

  def handle_message(%TradeRemoveItem{index: index}, state) do
    TradeHandler.handle_remove_item(state, index)
  end

  def handle_message(%TradeSetZeny{amount: amount}, state) do
    TradeHandler.handle_set_zeny(state, amount)
  end

  def handle_message(%TradeLock{}, state), do: TradeHandler.handle_lock(state)
  def handle_message(%TradeConfirm{}, state), do: TradeHandler.handle_confirm(state)
  def handle_message(%TradeCancel{}, state), do: TradeHandler.handle_cancel(state, :cancelled)

  # PartyCreateRequest - Player creates a new party with themselves as leader.
  def handle_message(%PartyCreateRequest{} = msg, state) do
    PartyHandler.handle_create_request(msg, state)
  end

  # PartyInviteRequest - Leader invites a character to the party by id or name.
  def handle_message(%PartyInviteRequest{} = msg, state) do
    PartyHandler.handle_invite_request(msg, state)
  end

  # PartyInviteResponse - Invitee's accept/decline response to a pending invite.
  def handle_message(%PartyInviteResponse{} = msg, state) do
    PartyHandler.handle_invite_response(msg, state)
  end

  # PartyLeaveRequest - Player leaves their current party (leader leaving disbands it).
  def handle_message(%PartyLeaveRequest{} = msg, state) do
    PartyHandler.handle_leave_request(msg, state)
  end

  # PartyKickRequest - Leader removes a member from the party.
  def handle_message(%PartyKickRequest{} = msg, state) do
    PartyHandler.handle_kick_request(msg, state)
  end

  # PartyOptionsRequest - Leader toggles even-share EXP.
  def handle_message(%PartyOptionsRequest{} = msg, state) do
    PartyHandler.handle_options_request(msg, state)
  end

  # PartyLeaderRequest - Leader transfers leadership to another member.
  def handle_message(%PartyLeaderRequest{} = msg, state) do
    PartyHandler.handle_leader_request(msg, state)
  end

  # GuildCreateRequest - Player creates a guild with themselves as master
  # (consumes one Emperium on success).
  def handle_message(%GuildCreateRequest{} = msg, state) do
    GuildHandler.handle_create_request(msg, state)
  end

  # GuildInviteRequest - An INVITE-holder invites a character to the guild.
  def handle_message(%GuildInviteRequest{} = msg, state) do
    GuildHandler.handle_invite_request(msg, state)
  end

  # GuildInviteResponse - Invitee's accept/decline response to a pending invite.
  def handle_message(%GuildInviteResponse{} = msg, state) do
    GuildHandler.handle_invite_response(msg, state)
  end

  # GuildLeaveRequest - Player leaves their guild (master leaving disbands it).
  def handle_message(%GuildLeaveRequest{} = msg, state) do
    GuildHandler.handle_leave_request(msg, state)
  end

  # GuildExpelRequest - An EXPEL-holder removes a member from the guild.
  def handle_message(%GuildExpelRequest{} = msg, state) do
    GuildHandler.handle_expel_request(msg, state)
  end

  # GuildNoticeEditRequest - A :notice-holder edits the guild notice.
  def handle_message(%GuildNoticeEditRequest{} = msg, state) do
    GuildHandler.handle_notice_edit_request(msg, state)
  end

  # GuildPositionEditRequest - A :positions-holder edits one position slot.
  def handle_message(%GuildPositionEditRequest{} = msg, state) do
    GuildHandler.handle_position_edit_request(msg, state)
  end

  # GuildMemberPositionRequest - Master assigns a member to a position slot.
  def handle_message(%GuildMemberPositionRequest{} = msg, state) do
    GuildHandler.handle_member_position_request(msg, state)
  end

  # GuildSkillUpRequest - Master spends one guild skill point.
  def handle_message(%GuildSkillUpRequest{} = msg, state) do
    GuildHandler.handle_skill_up_request(msg, state)
  end

  # GuildEmblemUploadRequest - Master uploads a new 24x24 BMP emblem.
  def handle_message(%GuildEmblemUploadRequest{} = msg, state) do
    GuildHandler.handle_emblem_upload_request(msg, state)
  end

  # GuildEmblemRequest - Client fetches a guild's current emblem blob.
  def handle_message(%GuildEmblemRequest{} = msg, state) do
    GuildHandler.handle_emblem_request(msg, state)
  end

  # GuildAllianceRequest - Guild master requests an alliance with another guild.
  def handle_message(%GuildAllianceRequest{} = msg, state) do
    GuildHandler.handle_alliance_request(msg, state)
  end

  # GuildAllianceResponse - Target guild master's accept/decline of a pending
  # alliance request.
  def handle_message(%GuildAllianceResponse{} = msg, state) do
    GuildHandler.handle_alliance_response(msg, state)
  end

  # GuildAllianceBreakRequest - Guild master breaks an existing alliance.
  def handle_message(%GuildAllianceBreakRequest{} = msg, state) do
    GuildHandler.handle_alliance_break_request(msg, state)
  end

  # GuildAntagonistRequest - Guild master declares antagonist status against
  # another guild.
  def handle_message(%GuildAntagonistRequest{} = msg, state) do
    GuildHandler.handle_antagonist_request(msg, state)
  end

  # GuildAntagonistRemoveRequest - Guild master removes an existing antagonist
  # relation.
  def handle_message(%GuildAntagonistRemoveRequest{} = msg, state) do
    GuildHandler.handle_antagonist_remove_request(msg, state)
  end

  # NpcTalk - Player clicked an NPC unit (protobuf analogue of CZ_CONTACTNPC 0x0090).
  def handle_message(%NpcTalk{npc_id: gid}, state) do
    NpcInteractionHandler.handle_talk(gid, state)
  end

  # NpcInteract - Player's response to the pending NpcDialog.
  def handle_message(%NpcInteract{} = msg, state) do
    NpcInteractionHandler.handle_interact(msg, state)
  end

  # SkillMenuReply - Player's choice from the pending SkillMenu. Validated
  # against the parked offer; a stale or forged reply is dropped there.
  def handle_message(%SkillMenuReply{} = msg, state) do
    SkillMenuHandler.handle_reply(msg, state)
  end

  # NpcBuyRequest - Player buys items from a clicked NPC shop. The buyer is the
  # sole writer, so the handler runs the buy transaction inline in this session.
  def handle_message(%NpcBuyRequest{} = msg, state) do
    NpcShopHandler.buy(state, msg)
  end

  # NpcShopClose - Player closed the shop window without a deal.
  def handle_message(%NpcShopClose{}, state) do
    NpcShopHandler.close_window(state)
  end

  # NpcSellRequest - Player sells items back to a clicked NPC shop. The seller is
  # the sole writer, so the handler runs the sell transaction inline in this session.
  def handle_message(%NpcSellRequest{} = msg, state) do
    NpcShopHandler.sell(state, msg)
  end

  # WaitingRoomJoinRequest - Player joins a chat room (clicks its bubble).
  def handle_message(%WaitingRoomJoinRequest{room_id: room_id, password: password}, state) do
    WaitingRoomHandler.join(state, room_id, password)
  end

  # WaitingRoomCreateRequest - Player opens their own chat room (NV_BASIC >= 4).
  def handle_message(
        %WaitingRoomCreateRequest{
          title: title,
          password: password,
          limit: limit,
          public: public?
        },
        state
      ) do
    WaitingRoomHandler.create(state, title, password, limit, public?)
  end

  # WaitingRoomKickRequest - Room owner kicks a member by name.
  def handle_message(%WaitingRoomKickRequest{name: name}, state) do
    WaitingRoomHandler.kick(state, name)
  end

  # WaitingRoomChangeOwnerRequest - Room owner hands the room to a member by name.
  def handle_message(%WaitingRoomChangeOwnerRequest{name: name}, state) do
    WaitingRoomHandler.change_owner(state, name)
  end

  # WaitingRoomChangeStatusRequest - Room owner edits title, password, limit, and public flag.
  def handle_message(
        %WaitingRoomChangeStatusRequest{
          title: title,
          password: password,
          limit: limit,
          public: public?
        },
        state
      ) do
    WaitingRoomHandler.change_status(state, title, password, limit, public?)
  end

  # WaitingRoomLeaveRequest - Player leaves the waiting room they are currently in.
  def handle_message(%WaitingRoomLeaveRequest{}, state) do
    WaitingRoomHandler.leave(state)
  end

  # WaitingRoomChatRequest - Player chats inside their current waiting room.
  def handle_message(%WaitingRoomChatRequest{message: message}, state) do
    WaitingRoomHandler.chat(state, message)
  end

  def handle_message(message, state) do
    Logger.warning(
      "Dropping unrecognized inbound message #{inspect(message.__struct__)} in PacketHandler " <>
        "(unhandled client intent or forged authoritative message)"
    )

    {:noreply, state}
  end

  defp start_navigation(state, target, request) do
    NavigationHandler.start(state, target,
      flag: request.flag,
      hide_window: request.hide_window
    )
  end

  # Reads the player's learned NV_BASIC level and gates the action via
  # `NvBasic.allows_action?/2`. Returns `:ok` when the player lacks a stats
  # struct (e.g. pre-spawn), so an early client action never crashes the session.
  # NV_BASIC >= 3 gate.
  # NOTE: also bypass when SU_BASIC_SKILL >= 1 is implemented.
  # A sit or stand request stops a walk in progress and ends the attack first,
  # whatever follows.
  defp handle_posture_request(%ActionRequest{action: 2}, state) do
    state = state |> MovementHandler.stop_for_action() |> CombatActionHandler.end_attack()

    case nv_basic_gate(state, :sit) do
      :ok ->
        SitHandler.handle_sit_request(state)

      {:error, _} ->
        Logger.warning("Player blocked from sitting: NV_BASIC level too low")
        {:noreply, state}
    end
  end

  # Standing up is gated the same as sitting in rAthena (DMG_SIT_DOWN path
  # checks NV_BASIC < 3); a player who can't sit can't stand either.
  defp handle_posture_request(%ActionRequest{action: 3}, state) do
    state = state |> MovementHandler.stop_for_action() |> CombatActionHandler.end_attack()

    case nv_basic_gate(state, :sit) do
      :ok ->
        SitHandler.handle_stand_request(state)

      {:error, _} ->
        Logger.warning("Player blocked from standing: NV_BASIC level too low")
        {:noreply, state}
    end
  end

  defp nv_basic_gate(%{game_state: %PlayerState{stats: %Stats{} = stats}}, action),
    do: NvBasic.allows_action?(Stats.effective_skills(stats), action)

  defp nv_basic_gate(_state, _action), do: :ok

  defp potion_pitcher_target(target_id) do
    case UnitRegistry.get_unit(:homunculus, target_id) do
      {:ok, _entry} -> {:homunculus, target_id}
      {:error, :not_found} -> target_id
    end
  end
end

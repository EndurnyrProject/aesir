defmodule Aesir.ZoneServer.Unit.Player.Handlers.LootHandler do
  @moduledoc """
  Kill-reward glue for a player session: drop rolling for the killing blow's
  reward owner (`{:mob_killed, ...}`), its TaeKwon Mission credit
  (`{:mission_kill, ...}`) and quest kill credit with its extra quest drops
  (`{:quest_kill, ...}`).
  """

  require Logger

  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.Fame
  alias Aesir.ZoneServer.Mmo.Fame.Store, as: FameStore
  alias Aesir.ZoneServer.Mmo.ItemDrop.DropCalculator
  alias Aesir.ZoneServer.Mmo.ItemDrop.LootOwnership
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.Production.OreTable
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Player.Handlers.FameHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.QuestInfoView
  alias Aesir.ZoneServer.Unit.Player.QuestLog
  alias Aesir.ZoneServer.Unit.Player.QuestPersistence
  alias Aesir.ZoneServer.Unit.Player.QuestView
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @finding_ore 106
  @task_supervisor Aesir.ZoneServer.TaskSupervisor

  @doc """
  Routes a `:loot`-enveloped session message to its handler. `PlayerSession`'s
  single `handle_info({:loot, msg}, state)` clause delegates here; each head
  returns the GenServer-native `{:noreply, state}` tuple.
  """
  @spec info(term(), map()) :: {:noreply, map()}
  def info({:mob_killed, payload}, state), do: mob_killed(payload, state)
  def info({:kill_gain, payload}, state), do: kill_gain_reward(payload, state)
  def info({:mission_kill, mob_id}, state), do: mission_kill(mob_id, state)
  def info({:quest_kill, kill}, state), do: quest_kill(kill, state)

  @doc """
  EXP for the kill is granted separately, per eligible typed contributor, via
  `{:progression, {:mob_kill_exp, base, job, mob_race, mob_class}}`
  (`Unit.Mob.KillExp.distribute_typed/7`); this handler only rolls and places
  this reward-owner session's drops. Ore Discovery additionally requires an
  actual player final source.
  """
  @spec mob_killed(map(), map()) :: {:noreply, map()}
  def mob_killed(payload, state), do: mob_killed(payload, state, &:rand.uniform/1)

  @doc false
  @spec mob_killed(map(), map(), (pos_integer() -> pos_integer())) :: {:noreply, map()}
  def mob_killed(payload, state, rng) do
    recipient = egg_recipient(payload)

    state =
      payload
      |> maybe_drop_items(state, rng, recipient)
      |> grant_drop_eggs(recipient, state)

    {:noreply, maybe_credit_zeny(payload, state, rng)}
  end

  @doc "Rolls ordinary loot using priority for level, ore and eggs, without a killer's bonuses."
  @spec drop_without_killer(map()) :: :ok
  def drop_without_killer(%{ownership: ownership, map: map, x: x, y: y} = payload) do
    owner = ownership.first
    {level, ore} = priority_stats(owner, payload.mob_level)

    {eggs, rolled} =
      payload.drops
      |> DropCalculator.roll(0, level, payload.mob_level, 0, map, x, y,
        fixed_item_drop: payload.fixed_item_drop? or is_nil(owner)
      )
      |> take_eggs(owner, map, x, y)

    items =
      maybe_discover_ore(rolled, ore, x, y, &:rand.uniform/1, {:player, owner}) ++
        DropCalculator.scatter_loot(payload.looted_items, map, x, y)

    if items != [],
      do: Coordinator.drop_items(map, items, x, y, ownership: {ownership, payload.boss?})

    if eggs != [], do: send_eggs(eggs, owner, nil)
    :ok
  end

  defp priority_stats(nil, level), do: {level, 0}

  defp priority_stats(owner, level) do
    case UnitRegistry.get_unit(:player, owner) do
      {:ok, {_, %{stats: %Stats{} = stats}, _}} ->
        {stats.progression.base_level, Stats.skill_level(stats, @finding_ore)}

      _ ->
        {level, 0}
    end
  end

  # A rolled pet egg is granted to the top loot owner, or, if there is none,
  # to the killer if that was a player.
  # With neither, it drops to the floor like any item.
  # Another owner's session receives it off this process, so no session ever
  # calls into another.
  defp egg_recipient(%{ownership: %LootOwnership{first: first}}) when is_integer(first),
    do: first

  defp egg_recipient(%{final_source: {:player, char_id}}), do: char_id
  defp egg_recipient(_payload), do: nil

  defp grant_drop_eggs([], _recipient, state), do: state

  defp grant_drop_eggs(eggs, recipient, %{game_state: %{character_id: recipient}} = state),
    do: Enum.reduce(eggs, state, &grant_own_egg/2)

  defp grant_drop_eggs(eggs, recipient, state), do: send_eggs(eggs, recipient, state)

  defp grant_own_egg(item_id, state) do
    {:reply, _reply, state} = ScriptEffectHandler.handle_script_apply({:give_egg, item_id}, state)
    state
  end

  defp send_eggs(eggs, owner, state) do
    with {:ok, pid} <- UnitRegistry.get_player_pid(owner) do
      {:ok, _task} =
        Task.Supervisor.start_child(@task_supervisor, fn ->
          Enum.each(eggs, &give_remote_egg(pid, &1))
        end)
    end

    state
  end

  defp give_remote_egg(pid, item_id) do
    PlayerSession.script_apply(pid, {:give_egg, item_id})
  catch
    :exit, _reason -> :ok
  end

  defp maybe_credit_zeny(%{mob_level: mob_level}, state, rng) do
    case Map.get(state.game_state.stats.modifiers.equipment, :get_zeny) do
      {rate, amount} when rate > 0 and amount != 0 ->
        credit_random_zeny(rate, amount, mob_level, state, rng)

      _missing ->
        state
    end
  end

  defp maybe_credit_zeny(_payload, state, _rng), do: state

  defp credit_random_zeny(rate, amount, mob_level, state, rng) do
    if rng.(100) <= min(rate, 100) do
      max_amount = if amount > 0, do: amount, else: -mob_level * amount

      {_reply, state} =
        ScriptEffectHandler.apply_op({:credit_zeny, rng.(max(max_amount, 1))}, state)

      state
    else
      state
    end
  end

  @doc """
  Grants the killing player the on-kill HP/SP gain equipment bonuses matching
  the killing blow's attack type (`{:loot, {:kill_gain, ...}}`, broadcast
  independently of drops).

  Only the player's own killing blow counts — a homunculus/slave kill credits
  the owner's rewards but not their on-kill gain — and only weapon/magic blows
  are eligible. Learned passives add flat SP on top (`Passives.kill_sp_gain/2`,
  Soul Drain). The heal is a raw forced grant (no received-heal scaling).
  """
  @spec kill_gain_reward(map(), map()) :: {:noreply, map()}
  def kill_gain_reward(%{final_source: {:player, char_id}, kill_bf: kill_bf} = payload, state)
      when kill_bf in [:melee, :ranged, :magic] do
    if char_id == state.game_state.character_id do
      stats = state.game_state.stats
      {hp, sp} = kill_gain(kill_bf, stats.modifiers.equipment, Map.get(payload, :mob_race))

      kill = %{
        kill_bf: kill_bf,
        skill_id: Map.get(payload, :skill_id),
        mob_level: Map.get(payload, :mob_level, 0)
      }

      sp = sp + Passives.kill_sp_gain(stats, kill)

      {:noreply, state} = HealthHandler.gain_hp(hp, state)
      HealthHandler.restore_sp(sp, state)
    else
      {:noreply, state}
    end
  end

  def kill_gain_reward(_payload, state), do: {:noreply, state}

  @doc """
  Credits a final kill of `mob_id` to the holder's TaeKwon Mission
  (`TaekwonMission.credit/3`; a replacement is drawn for the holder's current
  base level).

  A counted kill stores the new count and tells nothing. A completion stores
  the replacement target, its count and the fame award in one row update, then
  tells the holder its fame (refreshing the TaeKwon board) and its new target.
  A job no board ranks completes without fame. When the store fails, the
  Mission and fame stay as they were and nothing is told.
  """
  @spec mission_kill(pos_integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def mission_kill(mob_id, %{game_state: player} = state) do
    replacement = fn ->
      SummonGroups.pick_mission({:replacement, player.stats.progression.base_level})
    end

    case TaekwonMission.credit(player.taekwon_mission, mob_id, replacement) do
      :ignore -> {:noreply, state}
      {:progress, mission} -> count_mission_kill(mission, state)
      {:completed, mission, points} -> complete_mission(mission, points, state)
    end
  end

  defp count_mission_kill(mission, %{game_state: player} = state) do
    case FameStore.persist_mission_count(player.character_id, mission.count) do
      :ok -> {:noreply, StateCommit.commit(state, %{player | taekwon_mission: mission})}
      {:error, reason} -> mission_store_failed(reason, state)
    end
  end

  defp complete_mission(mission, points, %{game_state: player} = state) do
    awarded = Fame.award(player, points)

    total =
      if awarded.pending_fame_awards == player.pending_fame_awards, do: nil, else: awarded.fame

    case FameStore.complete_mission(player.character_id, mission, total) do
      :ok ->
        awarded = if total, do: FameHandler.publish(state.connection_pid, awarded), else: awarded
        :ok = TaekwonMission.notify(state.connection_pid, mission)
        {:noreply, StateCommit.commit(state, %{awarded | taekwon_mission: mission})}

      {:error, reason} ->
        mission_store_failed(reason, state)
    end
  end

  defp mission_store_failed(reason, state) do
    Logger.error(
      "Failed to store the TaeKwon Mission of character #{state.game_state.character_id}: " <>
        inspect(reason)
    )

    {:noreply, state}
  end

  defp kill_gain(:melee, equipment, mob_race) do
    {Map.get(equipment, :hp_gain_value, 0),
     Map.get(equipment, :sp_gain_value, 0) + sp_gain_race(equipment, mob_race)}
  end

  defp kill_gain(:ranged, equipment, _mob_race) do
    {0, Map.get(equipment, :long_sp_gain_value, 0)}
  end

  defp kill_gain(:magic, equipment, _mob_race) do
    {Map.get(equipment, :magic_hp_gain_value, 0), Map.get(equipment, :magic_sp_gain_value, 0)}
  end

  defp sp_gain_race(equipment, mob_race) do
    race = bonus_race(mob_race)

    Map.get(equipment, {:sp_gain_race, race}, 0) +
      Map.get(equipment, {:sp_gain_race, :all}, 0)
  end

  @doc """
  Credits a monster kill against this session's not-complete quests
  (`Unit.Mob.QuestHuntCredit`), one quest at a time in walk order.

  For each quest the matching objectives move (`QuestLog.tick_quest/3`, judged
  on this player's map), the moved quest is written through to
  `character_quests` with one `QuestHuntProgress` per moved objective, and
  then each of the quest's drop rows for this monster is granted: a row below
  10000 is rolled out of 10000, an unknown item is skipped, and one item is
  added whatever the row's count, identified as the item's obtain rule says,
  with a refused add reported as an `ItemAddFailed`. With any not-complete
  quest the map's quest icons are re-evaluated afterwards. A player with none
  is untouched.
  """
  @spec quest_kill(map(), map()) :: {:noreply, map()}
  def quest_kill(kill, state), do: quest_kill(kill, state, &:rand.uniform/1)

  @doc false
  @spec quest_kill(map(), map(), (pos_integer() -> pos_integer())) :: {:noreply, map()}
  def quest_kill(kill, %{game_state: game_state} = state, rng) do
    case QuestLog.available(game_state.quest_log) do
      [] ->
        {:noreply, state}

      quests ->
        kill = Map.put(kill, :map, game_state.map_name)

        state =
          Enum.reduce(quests, state, fn {quest_id, _entry}, state ->
            state
            |> credit_quest_objectives(quest_id, kill)
            |> grant_quest_drops(quest_id, kill.mob_id, rng)
          end)

        QuestInfoView.request_refresh()
        {:noreply, state}
    end
  end

  defp credit_quest_objectives(%{game_state: game_state} = state, quest_id, kill) do
    case QuestLog.tick_quest(game_state.quest_log, quest_id, kill) do
      {_quest_log, []} ->
        state

      {quest_log, changes} ->
        QuestPersistence.upsert(
          game_state.character_id,
          {quest_id, Map.fetch!(quest_log, quest_id)}
        )

        push_quest_progress(state.connection_pid, changes)
        StateCommit.commit(state, %{game_state | quest_log: quest_log})
    end
  end

  defp grant_quest_drops(state, quest_id, mob_id, rng) do
    quest_id
    |> QuestLog.drops_for_kill(mob_id)
    |> Enum.reduce(state, &grant_quest_drop(&1, &2, rng))
  end

  defp grant_quest_drop(%{item_id: item_id, rate: rate}, state, rng) do
    with true <- rate >= 10_000 or rng.(10_000) <= rate,
         {:ok, item} <- ItemManagement.get_item_by_id(item_id) do
      identify = if ItemDefinition.identified_on_obtain?(item), do: 1, else: 0
      settle_quest_drop(InventoryManager.handle_give_item(item, 1, state, %{identify: identify}))
    else
      _skipped -> state
    end
  end

  defp settle_quest_drop({:ok, state}), do: state
  defp settle_quest_drop({:error, _reason, state}), do: state

  # Rolls the slain mob's drop table from the reward owner's session (the only
  # place holding both the table and the reward owner's stats) and places results as
  # ground items through the map coordinator. Legacy payloads without a drop
  # table fall through to the no-op clause.
  defp maybe_drop_items(%{ownership: ownership, boss?: boss?} = payload, state, rng, recipient) do
    maybe_drop_items(payload, state, rng, recipient, ownership: {ownership, boss?})
  end

  defp maybe_drop_items(payload, state, rng, recipient),
    do: maybe_drop_items(payload, state, rng, recipient, [])

  defp maybe_drop_items(
         %{drops: drops, mob_level: mob_level, map: map, x: x, y: y} = payload,
         state,
         rng,
         recipient,
         opts
       ) do
    stats = state.game_state.stats
    luk = Stats.get_effective_stat(stats, :luk)
    base_level = stats.progression.base_level
    char_id = state.game_state.character_id

    drop_bonus =
      :player
      |> ModifierCalculator.get_all_modifiers(char_id)
      |> Map.get(:drop_rate, 0)
      |> Kernel.+(drop_add_race(stats.modifiers.equipment, Map.get(payload, :mob_race)))

    equip_drops =
      DropCalculator.roll_equipment_drops(
        stats.modifiers.equipment,
        Map.get(payload, :mob_race),
        Map.get(payload, :mob_id),
        map,
        x,
        y
      )

    {eggs, rolled} =
      drops
      |> DropCalculator.roll(luk, base_level, mob_level, drop_bonus, map, x, y,
        fixed_item_drop: Map.get(payload, :fixed_item_drop?, false)
      )
      |> take_eggs(recipient, map, x, y)

    items =
      rolled
      |> Kernel.++(equip_drops)
      |> maybe_discover_ore(
        Stats.skill_level(stats, @finding_ore),
        x,
        y,
        rng,
        Map.get(payload, :final_source, {:player, char_id})
      )

    items = items ++ DropCalculator.scatter_loot(Map.get(payload, :looted_items, []), map, x, y)

    case {items, opts} do
      {[], _opts} -> :ok
      {items, []} -> Coordinator.drop_items(map, items, x, y)
      {items, opts} -> Coordinator.drop_items(map, items, x, y, opts)
    end

    eggs
  end

  defp maybe_drop_items(_payload, _state, _rng, _recipient, _opts), do: []

  defp take_eggs(drops, nil, _map, _x, _y), do: {[], drops}
  defp take_eggs(drops, _recipient, map, x, y), do: DropCalculator.take_eggs(drops, map, x, y)

  defp drop_add_race(equipment, mob_race) do
    race = bonus_race(mob_race)

    Map.get(equipment, {:drop_add_race, race}, 0) +
      Map.get(equipment, {:drop_add_race, :all}, 0)
  end

  defp bonus_race(:player), do: RaceModifiers.player_race()
  defp bonus_race(race) when is_atom(race), do: race

  defp maybe_discover_ore(drops, finding_ore_level, x, y, rng, {:player, _id}) do
    if finding_ore_level > 0 do
      entries = OreTable.entries()
      {item_id, rate} = Enum.fetch!(entries, rng.(length(entries)) - 1)

      if rng.(10_000) <= rate,
        do: drops ++ [{item_id, 1, x, y, identified_on_obtain(item_id)}],
        else: drops
    else
      drops
    end
  end

  defp maybe_discover_ore(drops, _finding_ore_level, _x, _y, _rng, _final_source), do: drops

  # Ore discovery builds its item through the same drop-item construction as
  # the monster's table, so the obtain rule decides identification. An
  # unresolvable id is an ETC item there, which is identified.
  defp identified_on_obtain(item_id) do
    case ItemManagement.get_item_by_id(item_id) do
      {:ok, item} -> ItemDefinition.identified_on_obtain?(item)
      {:error, _reason} -> true
    end
  end

  defp push_quest_progress(connection_pid, changes) do
    Enum.each(changes, fn change ->
      MessageRouter.send_to(connection_pid, QuestView.quest_hunt_progress(change))
    end)
  end
end

defmodule Aesir.ZoneServer.SessionHelpers do
  @moduledoc """
  Helper functions for managing test sessions in integration tests.
  Provides utilities to create and manage simulated player sessions
  for testing multi-player interactions.
  """

  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.MapLoaded
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Starts a test player session with the given character data and puts it on
  its map the way a real login does: the session starts, the client's
  `MapLoaded` ack runs the full sync and the spawn, and the map-load
  invincibility is then ended through the session's own deadline path so the
  player can be targeted at once. The load-time packets reach the connection
  process like any other.

  ## Options
  - :character - A Character struct or map with character attributes
  - :connection_pid - Mock connection PID (optional, will create one if not provided)
  - :map_name - Map to spawn on (default: "prontera")
  - :position - Starting position as {x, y} tuple (default: {150, 150})
  - :invincible - Keep the map-load invincibility running (default: false)

  ## Examples

      session = start_player_session(
        character: %Character{id: 1, name: "TestHero"},
        map_name: "prontera",
        position: {155, 180}
      )

  ## Returns

      %{
        pid: pid(),
        character: %Character{},
        connection_pid: pid(),
        map_name: binary(),
        position: {integer(), integer()}
      }
  """
  def start_player_session(opts \\ []) do
    # Create or use provided character
    character = opts[:character] || create_test_character(opts)

    # Create mock connection process if not provided
    test_pid = self()

    connection_pid =
      opts[:connection_pid] ||
        spawn_link(fn ->
          connection_process_loop(test_pid)
        end)

    map_name = opts[:map_name] || character.last_map || "prontera"
    {x, y} = opts[:position] || {character.last_x || 150, character.last_y || 150}

    # The session spawns the player where the character record says it is,
    # so the requested map and position are written there first.
    character = %{character | last_map: map_name, last_x: x, last_y: y}
    ensure_account(character)

    {:ok, pid} =
      PlayerSession.start_link(%{
        character: character,
        connection_pid: connection_pid,
        return_to_save_point?: opts[:return_to_save_point?]
      })

    load_map(pid, Keyword.get(opts, :invincible, false))

    %{
      pid: pid,
      character: character,
      connection_pid: connection_pid,
      map_name: map_name,
      position: {x, y}
    }
  end

  # The ack enters the player on the map inline, so the first round trip settles
  # the sync and the spawn; the spawn queues the quest-info refresh, which the
  # second settles. Ending the invincibility cancels its timer and sends the
  # session its own deadline for the published generation; the last round trip
  # settles that end.
  defp load_map(pid, invincible?) do
    PlayerSession.deliver_message(pid, %MapLoaded{})
    _spawned = PlayerSession.get_state(pid)
    %{game_state: game_state} = PlayerSession.get_state(pid)

    unless invincible? or game_state.invincible_timer == nil do
      cancel_session_timer(pid, game_state.invincible_timer)
      send(pid, {:invincibility, {:expire, game_state.invincible_generation}})
      _ended = PlayerSession.get_state(pid)
    end

    :ok
  end

  @doc "The milliseconds a live player session's timer has left, or `false`."
  @spec read_session_timer(pid(), reference()) :: non_neg_integer() | false
  def read_session_timer(pid, timer), do: in_session(pid, fn -> SessionTimers.read(timer) end)

  @doc "Cancels a live player session's timer."
  @spec cancel_session_timer(pid(), reference()) :: non_neg_integer() | false
  def cancel_session_timer(pid, timer), do: in_session(pid, fn -> SessionTimers.cancel(timer) end)

  # Only the session itself knows its timers.
  defp in_session(pid, fun) do
    test = self()
    ref = make_ref()

    :sys.replace_state(pid, fn state ->
      send(test, {ref, fun.()})
      state
    end)

    receive do
      {^ref, result} -> result
    end
  end

  @doc """
  Starts a test mob session.

  ## Options
  - :mob_id - The mob database ID (e.g., 1002 for Poring)
  - :unit_id - Unique unit ID for this mob instance
  - :map_name - Map to spawn on
  - :position - Starting position as {x, y} tuple
  - :hp - Current HP
  - :max_hp - Maximum HP
  - :level - Mob level
  - :dex - Mob DEX stat (default 10)
  - :agi - Mob AGI stat, feeds the mob's flee (default 10)
  - :atk / :atk2 - Database `Attack` and classic `Attack2` (default 10 each)
  - :modes - Mob mode list, e.g. `[:detector, :status_immune, :knockback_immune]` (default `[]`)
  - :drops - Mob drop table (default `[]`)
  - :mvp_exp - MVP experience (default `0`; a non-zero value makes the mob MVP-tier)
  - :mvp_drops - MVP drop table (default `[]`; a non-empty list makes the mob MVP-tier)
  - :respawn_time - Spawn config respawn delay in ms (default `5_000`)
  - :boss - Whether the spawn row is a `boss_monster` line (default `false`)
  - :awake - Whether to start the AI tick loop (default `false`). Test mobs are
    stationary targets; an awake mob's jittered idle tick can wander it off its
    cell and put it out of attack range, making combat tests flaky. Pass
    `awake: true` only when a test needs autonomous AI behavior.

  ## Examples

      mob = start_mob_session(
        mob_id: 1002,
        map_name: "prontera",
        position: {160, 160}
      )
  """
  def start_mob_session(opts \\ []) do
    # Default to Poring
    mob_id = opts[:mob_id] || 1002
    unit_id = opts[:unit_id] || :erlang.unique_integer([:positive])
    map_name = opts[:map_name] || "prontera"
    {x, y} = opts[:position] || {150, 150}

    # We need to create a minimal mob spawn and definition for the state
    mob_definition = %MobDefinition{
      id: mob_id,
      aegis_name: "TEST_MOB",
      name: "TestMob_#{mob_id}",
      level: opts[:level] || 1,
      hp: opts[:max_hp] || 100,
      sp: 50,
      base_exp: 10,
      job_exp: 5,
      atk: opts[:atk] || 10,
      atk2: opts[:atk2] || 10,
      matk: 0,
      def: 5,
      mdef: 3,
      stats: %{
        str: 10,
        agi: opts[:agi] || 10,
        vit: opts[:vit] || 10,
        int: 5,
        dex: opts[:dex] || 10,
        luk: opts[:luk] || 5
      },
      attack_range: 1,
      skill_range: 10,
      chase_range: 12,
      element: opts[:element] || {:neutral, 1},
      race: opts[:race] || :formless,
      size: :medium,
      walk_speed: 200,
      attack_delay: 1000,
      attack_motion: 500,
      client_attack_motion: 500,
      damage_motion: 400,
      ai_type: 0,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class(opts[:modes] || []),
      modes: opts[:modes] || [],
      drops: opts[:drops] || [],
      mvp_exp: opts[:mvp_exp] || 0,
      mvp_drops: opts[:mvp_drops] || []
    }

    mob_spawn = %MobSpawn{
      mob: mob_id,
      amount: 1,
      boss: opts[:boss] || false,
      respawn_time: opts[:respawn_time] || 5_000,
      spawn_area: %MobSpawn.SpawnArea{
        x: x,
        y: y,
        xs: 0,
        ys: 0
      }
    }

    # Build the state through the production constructor so the published
    # base/calculated snapshot exists, then apply the test's vitals.
    mob_state =
      MobState.new(unit_id, mob_definition, mob_spawn, map_name, x, y)
      |> override_test_vitals(opts)

    # Start the MobSession with correct argument structure. Test mobs default to
    # dormant so their idle AI tick can't wander them out of range mid-test.
    awake = Keyword.get(opts, :awake, false)
    {:ok, pid} = MobSession.start_link(%{state: mob_state, awake: awake})

    # Register the MobState module, matching production (Map.Coordinator). The
    # registry's module/state pair drives Unit behaviour dispatch (to_combatant,
    # update_position, build_entity_info); MobSession implements none of it.
    UnitRegistry.register_unit(:mob, unit_id, MobState, mob_state, pid)

    # Register in SpatialIndex
    SpatialIndex.add_unit(:mob, unit_id, x, y, map_name)

    %{
      pid: pid,
      unit_id: unit_id,
      mob_id: mob_id,
      mob_state: mob_state,
      map_name: map_name,
      position: {x, y}
    }
  end

  # The spawned definition already carries the test's HP ceiling; this only
  # applies the explicit current vitals and the optional SP ceiling.
  defp override_test_vitals(state, opts) do
    max_sp = opts[:max_sp] || state.calculated.max_sp
    calculated = %{state.calculated | max_sp: max_sp}
    base = %{state.base | max_sp: max_sp}

    %{
      state
      | base: base,
        calculated: calculated,
        hp: opts[:hp] || opts[:max_hp] || state.calculated.max_hp,
        sp: opts[:sp] || 50
    }
  end

  @doc """
  Gets the current state of a player session.

  ## Examples

      state = get_player_state(session.pid)
      assert state.hp > 0
  """
  def get_player_state(player_pid) when is_pid(player_pid) do
    PlayerSession.get_state(player_pid)
  end

  @doc """
  Gets the current state of a mob session.

  ## Examples

      state = get_mob_state(mob.pid)
      assert state.hp < state.max_hp
  """
  def get_mob_state(mob_pid) when is_pid(mob_pid) do
    MobSession.get_state(mob_pid)
  end

  @doc """
  Ends a player session, cleaning up all associated resources.

  ## Examples

      session = start_player_session()
      # ... run tests ...
      end_player_session(session)
  """
  def end_player_session(%{pid: pid, character: character}) do
    # Unregister from UnitRegistry
    UnitRegistry.unregister_player(character.id)

    # Remove from SpatialIndex
    SpatialIndex.remove_unit(:player, character.id)

    # Stop the process
    if Process.alive?(pid), do: GenServer.stop(pid, :normal)

    :ok
  end

  @doc """
  Ends a mob session, cleaning up all associated resources.

  ## Examples

      mob = start_mob_session()
      # ... run tests ...
      end_mob_session(mob)
  """
  def end_mob_session(%{pid: pid, unit_id: unit_id}) do
    # Unregister from UnitRegistry
    UnitRegistry.unregister_unit(:mob, unit_id)

    # Remove from SpatialIndex
    SpatialIndex.remove_unit(:mob, unit_id)

    # Stop the process
    if Process.alive?(pid), do: GenServer.stop(pid, :normal)

    :ok
  end

  @doc """
  Starts multiple player sessions for testing multi-player scenarios.

  ## Examples

      players = start_player_sessions(3, map_name: "prontera")
      assert length(players) == 3
  """
  def start_player_sessions(count, opts \\ []) when is_integer(count) and count > 0 do
    Enum.map(1..count, fn index ->
      character =
        create_test_character(
          Keyword.merge(opts,
            id: 1000 + index,
            name: "Player#{index}"
          )
        )

      start_player_session(Keyword.put(opts, :character, character))
    end)
  end

  @doc """
  Creates a PvP scenario with two players positioned near each other.

  ## Examples

      {attacker, defender} = create_pvp_scenario()
  """
  def create_pvp_scenario(attacker_opts \\ [], defender_opts \\ []) do
    attacker =
      start_player_session(
        Keyword.merge(
          [
            character: create_test_character(id: 1001, name: "Attacker"),
            position: {150, 150}
          ],
          attacker_opts
        )
      )

    defender =
      start_player_session(
        Keyword.merge(
          [
            character: create_test_character(id: 1002, name: "Defender"),
            position: {151, 150}
          ],
          defender_opts
        )
      )

    {attacker, defender}
  end

  @doc """
  Creates a player vs mob combat scenario.

  ## Examples

      {player, mob} = create_combat_scenario()
  """
  def create_combat_scenario(player_opts \\ [], mob_opts \\ []) do
    player =
      start_player_session(
        Keyword.merge(
          [
            position: {150, 150}
          ],
          player_opts
        )
      )

    mob =
      start_mob_session(
        Keyword.merge(
          [
            position: {151, 150}
          ],
          mob_opts
        )
      )

    {player, mob}
  end

  # Private helper functions

  # The session reads its account's group when it starts, so the account a
  # test character names must exist. The sequence is raised past the inserted
  # id so a later factory account cannot collide with it.
  defp ensure_account(%Character{account_id: id}) when is_integer(id) do
    if is_nil(Repo.get(Account, id)) do
      Repo.insert!(%Account{
        id: id,
        userid: "session_helper_#{id}",
        user_pass: "password",
        email: "session_helper_#{id}@test.local"
      })

      Repo.query!(
        "SELECT setval('accounts_id_seq', GREATEST($1, (SELECT last_value FROM accounts_id_seq)))",
        [id]
      )
    end

    :ok
  end

  defp ensure_account(_character), do: :ok

  defp create_test_character(opts) do
    %Character{
      id: opts[:id] || :erlang.unique_integer([:positive]),
      account_id: opts[:account_id] || 1,
      name: opts[:name] || "TestChar#{:rand.uniform(9999)}",
      char_num: opts[:char_num] || 0,
      class: opts[:class] || 0,
      base_level: opts[:base_level] || 1,
      base_exp: 0,
      job_level: opts[:job_level] || 1,
      job_exp: 0,
      zeny: opts[:zeny] || 500,
      str: opts[:str] || 5,
      agi: opts[:agi] || 5,
      vit: opts[:vit] || 5,
      int: opts[:int] || 5,
      dex: opts[:dex] || 5,
      luk: opts[:luk] || 5,
      hp: opts[:hp] || 100,
      max_hp: opts[:max_hp] || 100,
      sp: opts[:sp] || 50,
      max_sp: opts[:max_sp] || 50,
      status_point: opts[:status_point] || 0,
      skill_point: opts[:skill_point] || 0,
      learned_skills: opts[:learned_skills] || %{},
      last_map: opts[:last_map] || opts[:map_name] || "prontera",
      last_x: opts[:last_x] || elem(opts[:position] || {150, 150}, 0),
      last_y: opts[:last_y] || elem(opts[:position] || {150, 150}, 1),
      save_map: "prontera",
      save_x: 150,
      save_y: 150,
      hair: opts[:hair] || 1,
      hair_color: opts[:hair_color] || 1,
      clothes_color: opts[:clothes_color] || 0,
      weapon: opts[:weapon] || 0,
      shield: opts[:shield] || 0,
      head_top: opts[:head_top] || 0,
      head_mid: opts[:head_mid] || 0,
      head_bottom: opts[:head_bottom] || 0,
      robe: opts[:robe] || 0,
      online: true,
      delete_date: nil
    }
  end

  defp connection_process_loop(test_pid) do
    receive do
      :stop ->
        :ok

      {:send, channel, {_tag, proto}} ->
        # Proto structs ride the QuicConnection push path; capture the struct
        # directly (they have no build/1).
        send(test_pid, {:packet_sent, proto, channel})
        connection_process_loop(test_pid)

      _msg ->
        # Ignore unexpected messages
        connection_process_loop(test_pid)
    end
  end
end

defmodule Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandlerTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.ParamChange
  alias Aesir.Net.Resurrect
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Lifecycle.Event
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.Handlers.ExperienceHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandler
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  @level 50

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(CharacterPersistence, :update_stats, fn _id, _fields, _opts -> {:ok, %Character{}} end)

    stub(CharacterPersistence, :update_character, fn _id, _fields, _opts ->
      {:ok, %Character{}}
    end)

    :ok
  end

  describe "a killing hit on a Super Novice at 99% experience" do
    test "leaves the player standing at full HP and SP, invincible, under Mental Strength 5" do
      state = session()
      before = System.monotonic_time(:millisecond)
      {:noreply, saved} = kill(state)
      later = System.monotonic_time(:millisecond)

      %{game_state: %{stats: stats} = player} = saved
      %{character_id: id} = player

      assert {player.action_state, {player.x, player.y}} == {:idle, {150, 150}}
      assert stats.current_state.hp == stats.derived_stats.max_hp
      assert stats.current_state.sp == stats.derived_stats.max_sp
      assert Invincibility.active?({:player, id})

      steel_body = StatusStorage.get_status(:player, id, :sc_steelbody)
      assert steel_body.val1 == 5
      assert steel_body.expires_at in (before + 150_000)..(later + 150_000)

      {hp, max_hp} = {StatusParams.hp(), stats.derived_stats.max_hp}
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: ^hp, value: ^max_hp}}}
    end

    test "costs nothing a death costs" do
      before = %{session() | homunculus: build(:homunculus_state, lifecycle: :active)}
      %{character_id: id} = before.game_state
      :ok = Interpreter.apply_status(:player, id, :sc_blessing, val1: 10, duration: 60_000)

      {:noreply, saved} = kill(before)

      assert StatusStorage.has_status?(:player, id, :sc_blessing)
      assert saved.game_state.stats.progression == before.game_state.stats.progression
      assert saved.game_state.zeny == before.game_state.zeny
      assert DieCounter.count(saved.game_state) == 3
      assert SpiritSpheres.count(saved.game_state.spirit_spheres) == 2
      assert saved.homunculus == before.homunculus
    end

    test "shows observers a resurrection and no corpse, and is no death to the world" do
      :ok = Lifecycle.subscribe()
      state = session()
      %{character_id: id} = state.game_state

      kill(state)

      assert_received {:"$gen_cast", {:send_packet, %Resurrect{gid: ^id}}}
      assert_received {:send, _channel, {_tag, %Resurrect{gid: ^id}}}
      refute_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^id}}}
      refute_received {:unit_lifecycle, %Event{unit_id: ^id, reason: :death}}
    end

    test "is still a hit the player lived through" do
      {timer, casting} = casting(session())
      notice = %{notify_on_survive: {self(), __MODULE__, :rider}}

      {:noreply, saved} = HealthHandler.apply_damage(500, {:mob, 7}, notice, casting)

      assert saved.game_state.casting == nil
      assert Process.read_timer(timer) == false
      assert_received {:skill, {:deferred, __MODULE__, :rider}}
    end

    test "saves from a script's HP loss too" do
      state = session()
      {:noreply, saved} = HealthHandler.apply_forced_heal(-500, 0, state)

      assert PlayerState.living?(saved.game_state)

      assert saved.game_state.stats.current_state.hp ==
               saved.game_state.stats.derived_stats.max_hp
    end

    test "in Frenzy, which refuses the full heal, leaves 2 HP and the Frenzy" do
      state = session()
      %{character_id: id} = state.game_state
      :ok = StatusStorage.apply_status(:player, id, :sc_berserk, val1: 1, duration: 60_000)

      {:noreply, saved} = kill(state)

      assert saved.game_state.stats.current_state.hp == 2

      assert saved.game_state.stats.current_state.sp ==
               saved.game_state.stats.derived_stats.max_sp

      assert StatusStorage.has_status?(:player, id, :sc_berserk)
    end

    test "in Frenzy with full recovery equipment is back at full HP" do
      state = session()

      :ok =
        StatusStorage.apply_status(:player, state.game_state.character_id, :sc_berserk, val1: 1)

      state = put_in(state.game_state.stats.modifiers.equipment, %{restart_full_recover: 1})

      assert {:saved, saved} = RevivalHandler.guardian_angel(at_zero_hp(state))

      %{current_state: current, derived_stats: derived} = saved.game_state.stats
      assert current.hp == derived.max_hp
    end

    test "on a GvG map stays in place and loses its PvP points" do
      map = "revival_gvg"
      :ok = MapFlags.set_runtime(map, :gvg, true)
      state = session(%{map_name: map, pvp_point: -7})
      %{character_id: id} = state.game_state

      expect(CharacterPersistence, :update_character, fn ^id, %{pvp_point: 0}, _opts ->
        {:ok, %Character{}}
      end)

      {:noreply, saved} = kill(state)

      assert %{map_name: ^map, x: 150, y: 150, pending_map_load: nil, pvp_point: 0} =
               saved.game_state
    end

    test "off GvG maps the PvP points stay" do
      {:noreply, saved} = kill(session(%{pvp_point: -7}))
      assert saved.game_state.pvp_point == -7
    end
  end

  describe "who is saved" do
    test "a Super Novice or Super Baby, no other class" do
      for job <- [:super_novice, :super_baby] do
        assert {:saved, _state} = RevivalHandler.guardian_angel(session(%{}, progression(job)))
      end

      for job <- [:novice, :swordman, :soul_linker] do
        assert :none = RevivalHandler.guardian_angel(session(%{}, progression(job)))
      end
    end

    @tag game_mode: :renewal
    test "the expanded Super Novice classes too" do
      for job <- [:super_novice_e, :super_baby_e, :hyper_novice] do
        assert {:saved, _state} = RevivalHandler.guardian_angel(session(%{}, progression(job)))
      end
    end

    test "nobody below 99% of the next level" do
      almost = %{progression(:super_novice) | base_exp: needed(:super_novice) - 1}
      assert :none = RevivalHandler.guardian_angel(session(%{}, almost))
    end

    # The limit is 99_999_999, so 99_000_000 is the first experience at 99% of it.
    test "at the maximum base level the experience limit stands for the next level" do
      {:ok, job} = JobManagement.get_job_by_name(:super_novice)
      top = %{progression(:super_novice) | base_level: job.max_base_level}

      assert :none = RevivalHandler.guardian_angel(session(%{}, %{top | base_exp: 0}))
      assert :none = RevivalHandler.guardian_angel(session(%{}, %{top | base_exp: 98_999_999}))

      assert {:saved, _state} =
               RevivalHandler.guardian_angel(session(%{}, %{top | base_exp: 99_000_000}))
    end
  end

  describe "once per base level" do
    test "the second death of the level is a death" do
      {:noreply, saved} = kill(session())
      {:noreply, dead} = kill(saved)

      assert dead.game_state.action_state == :dead
      assert DieCounter.count(dead.game_state) == 4
    end

    test "a base level gained from experience arms it again, experience alone does not" do
      {:noreply, saved} = kill(session())

      {:noreply, same_level} = ExperienceHandler.handle_gain_exp(1, 0, saved)
      assert same_level.game_state.stats.progression.base_level == @level
      assert :none = RevivalHandler.guardian_angel(same_level)

      {:ok, next} = JobManagement.get_base_exp(:super_novice, @level)
      {:noreply, leveled} = ExperienceHandler.handle_gain_exp(next, 0, saved)
      assert leveled.game_state.stats.progression.base_level == @level + 1

      # Carried over 99% of level 50; put the player at 99% of level 51.
      exp = needed(:super_novice, @level + 1)
      leveled = put_in(leveled.game_state.stats.progression.base_exp, exp)
      assert {:saved, _state} = RevivalHandler.guardian_angel(leveled)
    end
  end

  defp kill(state), do: HealthHandler.apply_damage(10_000_000, {:mob, 7}, state)

  # 99% of the experience to the next level, rounded up.
  defp needed(job, level \\ @level) do
    {:ok, next} = JobManagement.get_base_exp(job, level)
    div(next * 99 + 99, 100)
  end

  defp progression(job) do
    {:ok, job_id} = AvailableJobs.job_name_to_id(job)

    %{
      job_id: job_id,
      base_level: @level,
      job_level: 10,
      base_exp: needed(job),
      job_exp: 5,
      skill_point: 0,
      status_point: 0
    }
  end

  # A hurt Super Novice with three deaths and two spheres, watched by an
  # observer whose session is the test process.
  defp session(attrs \\ %{}, progression \\ nil) do
    observer = build(:player_state)

    :ok =
      UnitRegistry.register_unit(:player, observer.character_id, PlayerState, observer, self())

    expires_at = System.monotonic_time(:millisecond) + 60_000
    {spheres, _sphere} = SpiritSpheres.summon(SpiritSpheres.new(), expires_at, 5)
    {spheres, _sphere} = SpiritSpheres.summon(spheres, expires_at, 5)

    player =
      build(
        :player_state,
        Map.merge(
          %{
            vars: %{DieCounter.var() => 3},
            zeny: 1_000,
            spirit_spheres: spheres,
            visible_players: MapSet.new([observer.character_id]),
            stats: %{progression: progression || progression(:super_novice)}
          },
          attrs
        )
      )

    %{character_id: id, map_name: map, x: x, y: y} = player
    stats = Calculator.calculate_stats(player.stats, id)

    player = %{
      player
      | stats: put_in(stats.current_state, %{stats.current_state | hp: 40, sp: 5})
    }

    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(id, x, y, map)

    build(:session_state, game_state: player)
  end

  defp at_zero_hp(state), do: put_in(state.game_state.stats.current_state.hp, 0)

  defp casting(state) do
    now = System.monotonic_time(:millisecond)
    timer = Process.send_after(self(), :cast_complete, 60_000)

    context = %{
      skill_id: 14,
      skill_level: 10,
      target: :self,
      element: :water,
      started_at: now,
      fixed_until: now,
      total_until: now + 60_000,
      timer_ref: timer,
      token: make_ref(),
      interruptible: true
    }

    {:ok, player} = PlayerState.transition_to(state.game_state, :casting, context)
    {timer, %{state | game_state: player}}
  end
end

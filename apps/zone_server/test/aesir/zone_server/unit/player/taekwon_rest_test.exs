defmodule Aesir.ZoneServer.Unit.Player.TaekwonRestTest do
  @moduledoc """
  Peaceful Break and Happy Break: their sitting recovery terms, which hold only
  with the TaeKwon rest, and how sitting and standing grant and end that rest
  for the player and its seated neighbors.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Inputs
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Timing
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    :ok
  end

  @breaks %{422 => 10, 423 => 10}

  describe "the recovery terms" do
    test "Peaceful and Happy Break recover only with the rest" do
      resting = breaker(stats: vitals(5_000, 500), taekwon_rest: true)

      # 30 * 10 + 10 * 5000 / 500 = 400 HP; 3 * 10 + 10 * 500 / 500 = 40 SP.
      assert Passives.sitting_regen(resting) == %{sitting_hp_regen: 400, sitting_sp_regen: 40}

      assert Passives.sitting_regen(%{resting | taekwon_rest: false}) ==
               %{sitting_hp_regen: 0, sitting_sp_regen: 0}
    end

    test "Kaina raises Happy Break's SP by 30% plus 10% per level" do
      skills = Map.put(@breaks, 466, 2)
      resting = breaker(stats: vitals(5_000, 503, skills), taekwon_rest: true)

      # 30 + 10 * 503 / 500 = 40, then 40 + 50 * 40 / 100 = 60.
      assert %{sitting_sp_regen: 60} = Passives.sitting_regen(resting)
    end

    test "heal on the 10 s sitting clock, each resource stopping when full" do
      resting = breaker(stats: vitals(5_000, 500), taekwon_rest: true)
      plan = resting |> inputs() |> NaturalHeal.plan()
      vitals = %{hp: 100, sp: 100, max_hp: 5_000, max_sp: 500}

      assert {0, 0, timing} = NaturalHeal.tick(plan, Timing.initial(), 9_999, vitals)
      assert {400, 40, _timing} = NaturalHeal.tick(plan, timing, 1, vitals)

      full_hp = %{vitals | hp: 5_000}
      assert {0, 40, _timing} = NaturalHeal.tick(plan, Timing.initial(), 10_000, full_hp)
    end
  end

  describe "sitting down" do
    test "grants the rest beside a seated Break holder of another party" do
      neighbor = neighbor(breaker(x: 151, action_state: :sitting, party_id: 9))
      own = breaker(party_id: 3)

      {:noreply, state} = SitHandler.handle_sit(session(own))

      assert state.game_state.taekwon_rest
      assert_receive {:cast, ^neighbor, {:action, {:taekwon_rest, :grant}}}
    end

    test "grants nothing alone, beside an untrained sitter, or beside a standing holder" do
      neighbor(build(:player_state, x: 151, action_state: :sitting))
      neighbor(breaker(x: 149))

      {:noreply, state} = SitHandler.handle_sit(session(breaker()))

      refute state.game_state.taekwon_rest
      refute_receive {:cast, _pid, _message}
    end

    test "off the map it counts only the seated holders there and gains nothing" do
      absent = build(:session_state, game_state: breaker())
      first = neighbor(breaker(x: 151, action_state: :sitting))

      {:noreply, state} = SitHandler.handle_sit(absent)
      refute state.game_state.taekwon_rest
      refute_received {:cast, _pid, _message}

      second = neighbor(breaker(x: 151, action_state: :sitting))

      {:noreply, state} = SitHandler.handle_sit(absent)
      refute state.game_state.taekwon_rest
      assert_receive {:cast, ^first, {:action, {:taekwon_rest, :grant}}}
      assert_receive {:cast, ^second, {:action, {:taekwon_rest, :grant}}}
    end

    test "an untrained sitter grants no one" do
      neighbor = neighbor(breaker(x: 151, action_state: :sitting))

      {:noreply, _state} = SitHandler.handle_sit(session(build(:player_state)))

      refute_receive {:cast, ^neighbor, _message}
    end
  end

  describe "standing up" do
    test "ends the rest of every player left without two seated holders" do
      neighbor = neighbor(breaker(x: 151, action_state: :sitting, taekwon_rest: true))

      {:noreply, state} = SitHandler.handle_stand(session(seated_breaker()))

      refute state.game_state.taekwon_rest
      assert_receive {:cast, ^neighbor, {:action, {:taekwon_rest, :end}}}
    end

    test "keeps the rest of players still beside two seated holders, itself included" do
      # Both neighbors sit within one cell of each other and of the stander.
      neighbor(breaker(x: 151, action_state: :sitting, taekwon_rest: true))
      neighbor(breaker(x: 151, y: 151, action_state: :sitting, taekwon_rest: true))

      {:noreply, state} = SitHandler.handle_stand(session(seated_breaker()))

      assert state.game_state.taekwon_rest
      refute_receive {:cast, _pid, _message}
    end

    test "leaving the map while seated settles the rest as a stand does" do
      neighbor = neighbor(breaker(x: 151, action_state: :sitting, taekwon_rest: true))

      state = SitHandler.stand_for_removal(session(seated_breaker()))

      assert state.game_state.action_state == :idle
      refute state.game_state.taekwon_rest
      assert_receive {:cast, ^neighbor, {:action, {:taekwon_rest, :end}}}
    end

    test "damage ends the rest of the player and its last seated neighbor" do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> :ok end)
      neighbor = neighbor(breaker(x: 151, action_state: :sitting, taekwon_rest: true))

      {:noreply, state} = HealthHandler.apply_damage(10, {:mob, 2}, session(seated_breaker()))

      refute state.game_state.taekwon_rest
      assert_receive {:cast, ^neighbor, {:action, {:taekwon_rest, :end}}}
    end

    test "a forced stand keeps every rest" do
      neighbor(breaker(x: 151, action_state: :sitting, taekwon_rest: true))

      {:noreply, state} = SitHandler.handle_force_stand(session(seated_breaker()))

      assert state.game_state.action_state == :idle
      assert state.game_state.taekwon_rest
      refute_receive {:cast, _pid, _message}
    end
  end

  describe "a neighbor's settlement" do
    test "a grant holds only while seated with a Break; an end always holds" do
      {:noreply, seated} = SitHandler.handle_rest(:grant, session(seated_breaker()))
      assert seated.game_state.taekwon_rest

      {:noreply, standing} = SitHandler.handle_rest(:grant, session(breaker()))
      refute standing.game_state.taekwon_rest

      {:noreply, ended} = SitHandler.handle_rest(:end, seated)
      refute ended.game_state.taekwon_rest
    end
  end

  defp seated_breaker, do: breaker(action_state: :sitting, taekwon_rest: true)

  defp breaker(attrs \\ []) do
    attrs = Map.new(attrs)
    stats = Map.get(attrs, :stats, vitals(1_000, 100))
    build(:player_state, Map.put(attrs, :stats, stats))
  end

  defp vitals(max_hp, max_sp, skills \\ @breaks) do
    %{
      derived_stats: %{max_hp: max_hp, max_sp: max_sp},
      progression: %{learned_skills: skills}
    }
  end

  defp session(%PlayerState{} = player) do
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    build(:session_state, game_state: player)
  end

  # A registered neighbor whose session relays every cast it gets to the test.
  defp neighbor(%PlayerState{} = player) do
    test = self()
    pid = spawn_link(fn -> relay(test) end)
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, pid)
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    pid
  end

  defp relay(test) do
    receive do
      {:"$gen_cast", message} ->
        send(test, {:cast, self(), message})
        relay(test)
    end
  end

  defp inputs(player) do
    %Inputs{
      stats: player.stats,
      modifiers: %{no_natural_hp_regen: true, no_natural_sp_regen: true},
      passive_regen: Passives.regen(player),
      sitting_regen: Passives.sitting_regen(player),
      no_regen_mask: 0,
      sitting?: true,
      walking?: false,
      overweight?: false,
      castle_bonus?: false,
      blocked?: false,
      tension_relax?: false
    }
  end
end

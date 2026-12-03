defmodule Aesir.ZoneServer.Unit.Player.TaekwonRankerVitalsTest do
  @moduledoc """
  A TaeKwon ranker's maximum HP and SP: the triple's stage in the formula, who
  gets it, and that a board change reaches the vitals only at the next
  recalculation, which clamps without refilling.
  """
  # Sync: the TaeKwon board is a named process with a named table that reads
  # the database from its own process through the shared sandbox.
  use Aesir.DataCase, async: false

  import Aesir.TestEtsSetup
  import Aesir.TestWait
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.StatusParams
  alias Aesir.Net.ParamChange
  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.Mechanics.PlayerFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.PlayerFormulas.Renewal
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatsManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  @taekwon 4046
  @star_gladiator 4047

  test "the triple scales the VIT/INT-adjusted base before equipment stats, flat and rate bonuses" do
    hp = %{
      base_hp: 2_700,
      vit: 33,
      equipment_vit: 4,
      flat_bonus: 100,
      equipment_rate: 10,
      modifier_rate: 5,
      transcendent?: false
    }

    sp = %{
      base_sp: 190,
      int: 20,
      equipment_int: 2,
      flat_bonus: 10,
      equipment_rate: 10,
      modifier_rate: 0,
      transcendent?: false
    }

    for formulas <- [Renewal, PreRenewal] do
      # 2700 * 1.33 * 3 + 4 + 100 = 10877; + 10% = 11964.7; + trunc(5%) 598.
      assert formulas.max_hp(Map.put(hp, :ranker?, true)) == 12_562
      # 190 * 1.2 * 3 + 2 + 10 = 696; + 10% = 765.6.
      assert formulas.max_sp(Map.put(sp, :ranker?, true)) == 765
      assert {formulas.max_hp(hp), formulas.max_sp(sp)} == {4_267, 264}
      # The upper-job bonus takes the place of the triple.
      assert formulas.max_hp(%{hp | transcendent?: true} |> Map.put(:ranker?, true)) == 5_304
    end
  end

  test "only a level-90 TaeKwon on the board gets the triple" do
    ranked = character(@taekwon, 90, 5)
    below = character(@taekwon, 89, 5)
    unranked = character(@taekwon, 90, 0)
    start_supervised!(TaekwonBoard)

    # TaeKwon level 90: 2700 HP and 190 SP in the job table, VIT and INT 1.
    assert vitals(ranked, @taekwon) == {8_181, 575}
    assert vitals(unranked, @taekwon) == {2_727, 191}
    assert vitals(below, @taekwon) == vitals(below, @taekwon, nil)
    # A board entry kept from before a job change does not count.
    assert vitals(ranked, @star_gladiator) == vitals(ranked, @star_gladiator, nil)
  end

  test "a board change alters max vitals only at full recalculation" do
    row = character(@taekwon, 90, 0)
    start_supervised!(TaekwonBoard)
    session = session(row)
    assert session.game_state.stats.derived_stats.max_hp == 2_727

    :ok = Store.persist(row.id, 5)
    :ok = TaekwonBoard.invalidate()
    assert_eventually(fn -> TaekwonBoard.member?(row.id) end)
    assert session.game_state.stats.derived_stats.max_hp == 2_727

    {:noreply, gained} = StatsManager.handle_recalculate_stats(session)
    stats = gained.game_state.stats
    assert {stats.derived_stats.max_hp, stats.derived_stats.max_sp} == {8_181, 575}
    assert {stats.current_state.hp, stats.current_state.sp} == {2_727, 191}
    max_hp_param = StatusParams.max_hp()
    assert_received {:send, _channel, {_tag, %ParamChange{var_id: ^max_hp_param, value: 8_181}}}

    full =
      put_in(gained.game_state.stats.current_state, %{stats.current_state | hp: 8_181, sp: 575})

    :ok = Store.persist(row.id, 0)
    :ok = TaekwonBoard.invalidate()
    assert_eventually(fn -> not TaekwonBoard.member?(row.id) end)

    {:noreply, evicted} = StatsManager.handle_recalculate_stats(full)
    stats = evicted.game_state.stats
    assert {stats.derived_stats.max_hp, stats.derived_stats.max_sp} == {2_727, 191}
    assert {stats.current_state.hp, stats.current_state.sp} == {2_727, 191}
  end

  defp character(class, base_level, fame),
    do: Aesir.Factory.insert(:character, class: class, base_level: base_level, fame: fame)

  defp vitals(row, job_id, player_id \\ :row) do
    player = player(row, job_id)
    id = if player_id == :row, do: row.id, else: player_id
    %{derived_stats: derived} = Calculator.calculate_stats(player.stats, id)
    {derived.max_hp, derived.max_sp}
  end

  defp session(row) do
    player = player(row, @taekwon)
    stats = Calculator.calculate_stats(player.stats, row.id)

    player = %{
      player
      | stats: %{stats | current_state: %{stats.current_state | hp: 2_727, sp: 191}}
    }

    :ok = UnitRegistry.register_unit(:player, row.id, PlayerState, player, self())
    build(:session_state, game_state: player)
  end

  defp player(row, job_id) do
    build(:player_state,
      character_id: row.id,
      stats: %{progression: %{job_id: job_id, base_level: row.base_level, job_level: 1}}
    )
  end
end

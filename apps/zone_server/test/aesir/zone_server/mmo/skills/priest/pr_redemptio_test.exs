defmodule Aesir.ZoneServer.Mmo.Skills.Priest.PrRedemptioTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Skill.CastTime
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrRedemptio
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!

  defp mode_value(renewal, pre_renewal) do
    %{renewal: renewal, pre_renewal: pre_renewal}[GameMode.mode()]
  end

  defp caster(party_id \\ 0) do
    %{
      character_id: 1_000,
      party_id: party_id,
      x: 100,
      y: 100,
      map_name: "prontera",
      skill_cooldowns: %{},
      act_delay_until: 0,
      stats: %{
        current_state: %{hp: 1_000, sp: 1_000},
        progression: %{
          base_level: 50,
          base_exp: 123_456,
          job_exp: 65_432,
          job_id: 8,
          learned_skills: %{1014 => 1}
        }
      }
    }
    |> Aesir.ZoneServer.PlayerStateFixture.build()
  end

  defp member(char_id, map_name \\ "prontera") do
    %Member{
      char_id: char_id,
      name: "Member#{char_id}",
      base_level: 99,
      online: true,
      map_name: map_name
    }
  end

  defp party_state(member_ids) do
    %PartyState{
      party_id: 7,
      name: "Priests",
      leader_char_id: 1_000,
      exp_share: false,
      item_pickup_share: false,
      members: Map.new(member_ids, &{&1, member(&1)})
    }
  end

  defp corpse(char_id, x, y, map_name \\ "prontera") do
    %PlayerState{
      character_id: char_id,
      x: x,
      y: y,
      map_name: map_name,
      action_state: :dead,
      stats: %{current_state: %{hp: 0}}
    }
  end

  test "exposes the declared definition and active timing" do
    assert {:ok, definition} = Catalog.by_id(1014)

    assert definition.max_level == 1
    assert definition.target_type == :self
    assert definition.damage_type == :no_damage
    assert definition.damage_kind == :magic
    assert definition.element == :holy
    assert definition.splash_radius == 14
    assert definition.cast_time == mode_value([3_200], [4_000])
    assert definition.fixed_cast_time == mode_value([800], [])
    assert definition.sp_cost == mode_value([800], [400])
    assert definition.ignore_dex

    assert CastTime.compute(definition, 1, %{dex: 200, int: 200}) ==
             mode_value(
               %{fixed: 800, variable: 3_200, total: 4_000},
               %{fixed: 0, variable: 4_000, total: 4_000}
             )
  end

  test "requires party membership" do
    caster = caster()

    assert {:failed, ^caster, :party_required} =
             PrRedemptio.cast(caster, :self, 1, PrRedemptio.definition())
  end

  test "a siege-ground cast fails after the payment and still leaves the caster at one HP" do
    target = corpse(2_000, 114, 100)

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000])} end)

    stub(UnitRegistry, :get_unit, fn :player, 2_000 ->
      {:ok, {PlayerState, target, self()}}
    end)

    stub(Rules, :ground?, fn "prontera" -> true end)
    reject(&PlayerSession.resurrect/3)

    assert {:failed, updated, :invalid_target} =
             PrRedemptio.cast(caster(7), :self, 1, PrRedemptio.definition())

    assert updated.stats.current_state.hp == 1
  end

  test "Redemptio map set: WoE:TE and battleground maps refuse the revive after the payment" do
    target = corpse(2_000, 114, 100)
    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000])} end)

    stub(UnitRegistry, :get_unit, fn :player, 2_000 ->
      {:ok, {PlayerState, target, self()}}
    end)

    reject(&PlayerSession.resurrect/3)

    for flag <- [:gvg_te, :gvg_te_castle, :battleground] do
      stub(MapFlags, :get, fn _map, checked -> checked == flag end)

      assert {:failed, updated, :invalid_target} =
               PrRedemptio.cast(caster(7), :self, 1, PrRedemptio.definition())

      assert updated.stats.current_state.hp == 1
    end
  end

  test "is catalogued but unavailable through ordinary Priest skill-point learning" do
    prior_ranks = [nv_basic: 9, al_dp: 10, al_heal: 10, al_incagi: 10, al_blessing: 9]

    learned =
      Map.new(prior_ranks, fn {name, rank} ->
        {:ok, definition} = Catalog.by_name(name)
        {definition.id, rank}
      end)

    progression = %PlayerProgression{
      base_level: 99,
      job_level: 50,
      base_exp: 0,
      job_exp: 0,
      job_id: 8,
      skill_point: 1,
      status_point: 0,
      job_change_levels: %{"second" => 40},
      learned_skills: learned
    }

    assert {:error, :not_in_tree} = SkillTree.can_learn(progression, 1014)
  end

  @tag game_mode: :renewal
  test "revives a nearby same-map party corpse at 50 percent and leaves the caster at one HP" do
    target_pid = self()
    target = corpse(2_000, 114, 100)

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000])} end)

    stub(UnitRegistry, :get_unit, fn :player, 2_000 ->
      {:ok, {PlayerState, target, target_pid}}
    end)

    expect(PlayerSession, :resurrect, fn ^target_pid, 1_000, 50 -> :ok end)

    assert {:ok, updated} =
             PrRedemptio.cast(caster(7), :self, 1, PrRedemptio.definition())

    assert updated.stats.current_state.hp == 1
    assert updated.stats.current_state.sp == 1_000
    assert updated.stats.progression.base_exp == 123_456
    assert updated.stats.progression.job_exp == 65_432
  end

  @tag game_mode: :renewal
  test "Renewal completion charges only the normal 800 SP cost and no experience" do
    target_pid = self()
    target = corpse(2_000, 114, 100)

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000])} end)

    stub(UnitRegistry, :get_unit, fn :player, 2_000 ->
      {:ok, {PlayerState, target, target_pid}}
    end)

    stub(PlayerSession, :resurrect, fn ^target_pid, 1_000, 50 -> :ok end)
    stub(ModifierCalculator, :get_all_modifiers, fn :player, 1_000 -> %{} end)

    assert {:ok, updated} = Interpreter.complete_cast(caster(7), 1014, 1, :self)

    assert updated.stats.current_state == %CurrentState{hp: 1, sp: 200}
    assert updated.stats.progression.base_exp == 123_456
    assert updated.stats.progression.job_exp == 65_432
  end

  @tag game_mode: :pre_renewal
  test "classic completion drains all SP and charges base experience for each revive short of five" do
    target_pid = self()
    target = corpse(2_000, 114, 100, "prt_fild08")

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000])} end)

    stub(UnitRegistry, :get_unit, fn :player, 2_000 ->
      {:ok, {PlayerState, target, target_pid}}
    end)

    stub(PlayerSession, :resurrect, fn ^target_pid, 1_000, 50 -> :ok end)
    stub(ModifierCalculator, :get_all_modifiers, fn :player, 1_000 -> %{} end)

    caster = %{caster(7) | map_name: "prt_fild08"}
    next_level = Leveling.next_base_exp(caster.stats.progression)
    assert next_level > 0

    assert {:ok, updated} = Interpreter.complete_cast(caster, 1014, 1, :self)

    assert updated.stats.current_state == %CurrentState{hp: 1, sp: 0}
    assert updated.stats.progression.base_exp == 123_456 - div(next_level * 4, 500)
    assert updated.stats.progression.job_exp == 65_432
  end

  @tag game_mode: :pre_renewal
  test "classic completion on a map without the experience penalty drains SP but charges no experience" do
    target_pid = self()
    target = corpse(2_000, 114, 100, "pvp_y_1-2")

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000])} end)

    stub(UnitRegistry, :get_unit, fn :player, 2_000 ->
      {:ok, {PlayerState, target, target_pid}}
    end)

    stub(PlayerSession, :resurrect, fn ^target_pid, 1_000, 50 -> :ok end)
    stub(ModifierCalculator, :get_all_modifiers, fn :player, 1_000 -> %{} end)

    assert MapFlags.get("pvp_y_1-2", :noexppenalty)
    caster = %{caster(7) | map_name: "pvp_y_1-2"}

    assert {:ok, updated} = Interpreter.complete_cast(caster, 1014, 1, :self)

    assert updated.stats.current_state == %CurrentState{hp: 1, sp: 0}
    assert updated.stats.progression.base_exp == 123_456
  end

  test "on a versus map a corpse with negative versus points is counted but stays dead" do
    target = %{corpse(2_000, 114, 100) | pvp_point: -5}

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000])} end)

    stub(UnitRegistry, :get_unit, fn :player, 2_000 ->
      {:ok, {PlayerState, target, self()}}
    end)

    stub(MapFlags, :get, fn "prontera", flag -> flag == :pvp end)
    reject(&PlayerSession.resurrect/3)
    {:ok, definition} = Catalog.by_name(:pr_redemptio)

    assert {:ok, updated} = PrRedemptio.cast(caster(7), :self, 1, definition)
    assert updated.stats.current_state.hp == 1
  end

  # In pre-renewal, Redemptio rejects the cast if current base EXP is below
  # its cost of 1% of the next level's base EXP requirement.
  @tag game_mode: :pre_renewal
  test "classic refuses the cast begin below 1% of the next level's experience" do
    caster = caster(7)
    next_level = Leveling.next_base_exp(caster.stats.progression)
    short = put_in(caster.stats.progression.base_exp, div(next_level, 100) - 1)
    enough = put_in(caster.stats.progression.base_exp, div(next_level + 99, 100))

    assert {:error, :insufficient_exp} =
             PrRedemptio.begin_attempt(short, :self, 1, PrRedemptio.definition())

    assert {:ok, ^enough} = PrRedemptio.begin_attempt(enough, :self, 1, PrRedemptio.definition())
  end

  @tag game_mode: :renewal
  test "renewal begins the cast with no experience" do
    empty = put_in(caster(7).stats.progression.base_exp, 0)
    assert {:ok, ^empty} = PrRedemptio.begin_attempt(empty, :self, 1, PrRedemptio.definition())
  end

  @tag game_mode: :pre_renewal
  test "classic still needs the listed 400 SP" do
    assert %{sp: 400} = PrRedemptio.dynamic_cost(caster(7), :self, 1, PrRedemptio.definition())

    low = put_in(caster(7).stats.current_state.sp, 300)
    assert %{sp: 400} = PrRedemptio.dynamic_cost(low, :self, 1, PrRedemptio.definition())
  end

  test "fails without changing caster HP when no party corpse is eligible" do
    living = %{
      corpse(2_000, 101, 100)
      | action_state: :idle,
        stats: %{current_state: %{hp: 100}}
    }

    out_of_range = corpse(2_001, 115, 100)
    other_map = corpse(2_002, 101, 100, "geffen")

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000, 2_001, 2_002])} end)

    stub(UnitRegistry, :get_unit, fn
      :player, 2_000 -> {:ok, {PlayerState, living, self()}}
      :player, 2_001 -> {:ok, {PlayerState, out_of_range, self()}}
      :player, 2_002 -> {:ok, {PlayerState, other_map, self()}}
    end)

    reject(&PlayerSession.resurrect/3)
    original = caster(7)

    assert {:failed, ^original, :no_targets} =
             PrRedemptio.cast(original, :self, 1, PrRedemptio.definition())

    assert original.stats.current_state.hp == 1_000
  end

  test "counts corpses before revival attempts and tries every eligible target" do
    test_pid = self()
    first_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    second_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    first = corpse(2_000, 114, 100)
    second = corpse(2_001, 100, 86)

    stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000, 2_000, 2_001])} end)

    stub(UnitRegistry, :get_unit, fn
      :player, 2_000 -> {:ok, {PlayerState, first, first_pid}}
      :player, 2_001 -> {:ok, {PlayerState, second, second_pid}}
    end)

    stub(PlayerSession, :resurrect, fn target_pid, 1_000, 50 ->
      send(test_pid, {:revival_attempt, target_pid})
      if target_pid == first_pid, do: {:error, :target_not_found}, else: :ok
    end)

    assert {:ok, updated} =
             PrRedemptio.cast(caster(7), :self, 1, PrRedemptio.definition())

    assert updated.stats.current_state.hp == 1
    assert_received {:revival_attempt, ^first_pid}
    assert_received {:revival_attempt, ^second_pid}
  end

  describe "cast SP requirements" do
    setup :set_mimic_from_context

    setup do
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1_000 -> %{} end)
      :ok
    end

    @tag game_mode: :pre_renewal
    test "classic rejects cast begin with 399 SP" do
      low = put_in(caster(7).stats.current_state.sp, 399)

      assert {:error, :insufficient_sp} = Interpreter.begin_cast(low, 1014, 1, :self)
    end

    @tag game_mode: :pre_renewal
    test "classic completion drains the remaining SP even when five revives waive the EXP penalty" do
      target_ids = Enum.to_list(2_000..2_004)
      stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000 | target_ids])} end)

      stub(UnitRegistry, :get_unit, fn :player, id when id in 2_000..2_004 ->
        {:ok, {PlayerState, corpse(id, 114, 100), self()}}
      end)

      stub(PlayerSession, :resurrect, fn _pid, 1_000, 50 -> :ok end)

      assert {:ok, updated} = Interpreter.complete_cast(caster(7), 1014, 1, :self)

      assert updated.stats.current_state.sp == 0
      assert updated.stats.progression.base_exp == 123_456
    end

    test "completing a cast with no party corpse spends only the listed SP" do
      stub(PartyManager, :get, fn 7 -> {:ok, party_state([1_000])} end)

      assert {:failed, updated, :no_targets} =
               Interpreter.complete_cast(caster(7), 1014, 1, :self)

      assert updated.stats.current_state == %CurrentState{hp: 1_000, sp: mode_value(200, 600)}
      assert updated.stats.progression.base_exp == 123_456
    end
  end
end

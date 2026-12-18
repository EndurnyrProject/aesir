defmodule Aesir.ZoneServer.Unit.Mob.CastFailureSkillTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.MobSkill.Selector
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmPotionpitcher
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsEnchantpoison
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsSplasher
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrKyrie
  alias Aesir.ZoneServer.Mmo.Skills.Professor.PfSoulburn
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaDispell
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @refused 9_000
  @failing 9_001
  @bolt 9_002
  @follow_up 9_003

  defmodule RefusedAtEnd do
    @moduledoc false
    @behaviour Active

    @impl Active
    def validate(_caster, _target, _level, _definition), do: {:error, :refused}

    @impl Active
    def cast(_caster, _target, _level, _definition), do: {:error, :unexpected_cast}
  end

  defmodule FailingEffect do
    @moduledoc false
    @behaviour Active

    @impl Active
    def validate(_caster, _target, _level, _definition), do: :ok

    @impl Active
    def cast(_caster, _target, _level, _definition), do: {:error, :unexpected_cast}

    @impl Active
    def mob_cast(_caster, _target, _level, _definition, _row), do: {:error, :effect_failed}
  end

  setup do
    definitions = %{
      @refused => build(:skill_definition, id: @refused, name: :refused, requires: []),
      @failing => build(:skill_definition, id: @failing, name: :failing, requires: []),
      @follow_up => build(:skill_definition, id: @follow_up, name: :failing, requires: []),
      @bolt =>
        build(:skill_definition,
          id: @bolt,
          name: :failing,
          target_type: :target_enemy,
          requires: []
        )
    }

    stub(Catalog, :by_id, &Map.fetch(definitions, &1))

    stub(Catalog, :active_module_for, fn
      :refused -> {:ok, RefusedAtEnd}
      :failing -> {:ok, FailingEffect}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    :ok
  end

  defp row(skill_id, cast_time, target \\ :self) do
    build(:mob_skill_row, skill_id: skill_id, state: :any, cast_time: cast_time, target: target)
  end

  defp after_row(skill_id),
    do: %{row(@follow_up, 0) | condition: %{type: :afterskill, value: skill_id}}

  defp placed_mob(attrs) do
    mob =
      build(
        :mob_state,
        [ai_awake: false, instance_id: System.unique_integer([:positive])] ++ attrs
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob)
    SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp placed_player(attrs) do
    player = build(:player_state, [x: 101, y: 100] ++ attrs)
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    SpatialIndex.add_unit(:player, player.character_id, player.x, player.y, player.map_name)
    player
  end

  defp placed_homunculus(owner_id) do
    gid = System.unique_integer([:positive])

    homunculus =
      build(:homunculus_state,
        id: gid,
        owner_character_id: owner_id,
        class_id: 6001,
        name: "Lif",
        world_gid: gid,
        lifecycle: :active,
        action_state: :idle,
        hp: 100
      )

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
    SpatialIndex.add_unit(:homunculus, gid, 101, 100, "prontera")
    gid
  end

  defp cast(mob, row) do
    {:ok, started} = CastingHandler.begin_cast(mob, row, 0)
    complete(started, row)
  end

  defp complete(started, %{cast_time: 0}), do: started

  defp complete(started, _row) do
    Process.cancel_timer(started.casting.timer_ref)
    {:noreply, completed} = CastingHandler.handle_cast_complete(started)
    Process.cancel_timer(completed.ai_timer_ref)
    completed
  end

  defp next_cast(mob, rows), do: Selector.select(mob, rows, now: 0, rng: fn _bound -> 0 end)

  test "a timed cast refused at its end leaves no current skill" do
    target = placed_player([])
    caster = placed_mob(x: 100, y: 100, target_ref: {:player, target.character_id})
    row = row(@bolt, 1_000, :target)

    {:ok, started} = CastingHandler.begin_cast(caster, row, 0)
    assert started.last_skill_id == @bolt
    assert Executor.run_cast(started, row, :cast_end) == {:ran, {:error, :effect_failed}}
    SpatialIndex.remove_unit(:player, target.character_id)

    assert Executor.run_cast(started, row, :cast_end) == {:refused, :no_target}
    assert complete(started, row).last_skill_id == nil
  end

  test "an instant cast refused at its end leaves no current skill" do
    caster = placed_mob(last_skill_id: @failing)

    assert cast(caster, row(@refused, 0)).last_skill_id == nil
  end

  for cast_time <- [0, 1_000] do
    test "a cast whose effect ran keeps its skill as current skill, and an afterskill row for it then fires (cast time #{cast_time})" do
      caster = placed_mob([])
      follow_up = after_row(@failing)

      casted = cast(caster, row(@failing, unquote(cast_time)))

      assert casted.last_skill_id == @failing
      assert next_cast(casted, [follow_up]) == {:cast, follow_up}
    end
  end

  test "an afterskill row does not fire after the same cast failed at its end" do
    caster = placed_mob([])

    casted = cast(caster, row(@refused, 0))

    assert next_cast(casted, [after_row(@refused)]) == nil
  end

  test "Venom Splasher keeps its skill without arming a pinned player who died on the map" do
    stub(Catalog, :by_id, fn 141 -> {:ok, AsSplasher.definition()} end)
    stub(Catalog, :active_module_for, fn :as_splasher -> {:ok, AsSplasher} end)
    player = placed_player([])
    id = player.character_id
    caster = placed_mob(x: 100, y: 100, target_ref: {:player, id})
    row = row(141, 1_000, :target)

    {:ok, started} = CastingHandler.begin_cast(caster, row, 0)
    UnitRegistry.update_unit_state(:player, id, %{player | action_state: :dead})

    assert Executor.run_cast(started, row, :cast_end) == {:ran, {:error, :no_target}}
    assert complete(started, row).last_skill_id == 141
  end

  test "a monster's Soul Siphon at a Homunculus is refused at its end and leaves no current skill" do
    stub(Catalog, :by_id, fn 375 -> {:ok, PfSoulburn.definition()} end)
    stub(Catalog, :active_module_for, fn :pf_soulburn -> {:ok, PfSoulburn} end)
    gid = placed_homunculus(42)
    caster = placed_mob(x: 100, y: 100, target_ref: {:homunculus, gid}, last_skill_id: @failing)

    row = %{row(375, 0, :target) | level: 5}
    assert Executor.run_cast(caster, row, :cast_begin) == {:refused, :invalid_target}
    assert cast(caster, row).last_skill_id == nil
  end

  test "a cast whose effect failed keeps the minimum action delay, a cast refused at its end does not" do
    assert cast(placed_mob(act_delay_until: 0), row(@failing, 0)).act_delay_until == 100
    assert cast(placed_mob(act_delay_until: 0), row(@refused, 0)).act_delay_until == 0
  end

  test "an attack skill at a unit that is not its enemy at its end is refused and leaves no current skill" do
    target = placed_mob(x: 101, y: 100)
    caster = placed_mob(x: 100, y: 100, target_ref: {:mob, target.instance_id})

    assert cast(caster, row(@bolt, 0, :target)).last_skill_id == nil
  end

  test "an attack is refused when its target disappears during cast-end checks" do
    target = placed_player([])
    id = target.character_id
    caster = placed_mob(target_ref: {:player, id})
    row = row(@bolt, 1_000, :target)
    {:ok, started} = CastingHandler.begin_cast(caster, row, 0)

    stub(Targeting, :castend_refusal, fn _caster, {:unit, {:player, ^id}}, _skill ->
      :ok = UnitRegistry.unregister_unit(:player, id)
      nil
    end)

    assert complete(started, row).last_skill_id == nil
  end

  test "an ordinary monster keeps Dispell as its current skill after casting at another ordinary monster" do
    stub(Catalog, :by_id, fn 289 -> {:ok, SaDispell.definition()} end)
    stub(Catalog, :active_module_for, fn :sa_dispell -> {:ok, SaDispell} end)
    stub(Dispel, :dispel, fn _target -> :ok end)
    target = placed_mob(x: 101, y: 100)
    caster = placed_mob(x: 100, y: 100, target_ref: {:mob, target.instance_id})

    assert cast(caster, %{row(289, 1_000, :target) | level: 5}).last_skill_id == 289
  end

  test "a summon can Dispell an enemy or its owner's party or guild, but not a neutral player" do
    stub(Catalog, :by_id, fn 289 -> {:ok, SaDispell.definition()} end)
    stub(Catalog, :active_module_for, fn :sa_dispell -> {:ok, SaDispell} end)
    stub(Dispel, :dispel, fn _target -> :ok end)
    owner = placed_player(party_id: 23, guild_id: 47)
    caster = placed_mob(owner_player_id: owner.character_id, last_skill_id: @failing)
    neutral = placed_player([])
    member = placed_player(party_id: 23)
    guildmate = placed_player(guild_id: 47)
    companion = placed_homunculus(member.character_id)
    enemy = placed_mob(x: 101, y: 100)
    row = %{row(289, 0, :target) | level: 5}

    assert cast(%{caster | target_ref: {:player, neutral.character_id}}, row).last_skill_id == nil

    for ally <- [member, guildmate] do
      assert cast(%{caster | target_ref: {:player, ally.character_id}}, row).last_skill_id == 289
    end

    assert cast(%{caster | target_ref: {:mob, enemy.instance_id}}, row).last_skill_id == 289
    assert cast(%{caster | target_ref: {:homunculus, companion}}, row).last_skill_id == 289
  end

  test "a summon's Potion Pitcher fails without healing a friend who left the party during the cast" do
    stub(Catalog, :by_id, fn 231 -> {:ok, AmPotionpitcher.definition()} end)
    stub(Catalog, :active_module_for, fn :am_potionpitcher -> {:ok, AmPotionpitcher} end)
    stub(Combat, :apply_heal, fn _type, _id, _amount, _source -> send(self(), :healed) end)
    owner = placed_player(party_id: 23)
    member = placed_player(party_id: 23, stats: %{current_state: %{hp: 30}})
    caster = placed_mob(owner_player_id: owner.character_id)
    row = %{row(231, 500, :friend) | condition: %{type: :friendhpltmaxrate, value: 60}}

    {:ok, started} = CastingHandler.begin_cast(caster, row, 0)
    assert started.casting.unit_target == {:unit, :player, member.character_id}
    UnitRegistry.update_unit_state(:player, member.character_id, %{member | party_id: 0})

    assert complete(started, row).last_skill_id == nil
    refute_received :healed
  end

  test "a summon's party-only support excludes guildmates who qualify for Potion Pitcher" do
    stub(Catalog, :by_id, fn
      138 -> {:ok, AsEnchantpoison.definition()}
      231 -> {:ok, AmPotionpitcher.definition()}
    end)

    stub(Catalog, :active_module_for, fn _skill -> {:ok, FailingEffect} end)
    owner = placed_player(party_id: 23, guild_id: 47)
    caster = placed_mob(owner_player_id: owner.character_id)
    guildmate = placed_player(guild_id: 47)
    member = placed_player(party_id: 23)
    at_guildmate = %{caster | target_ref: {:player, guildmate.character_id}}
    at_member = %{caster | target_ref: {:player, member.character_id}}

    assert cast(at_guildmate, row(231, 0, :target)).last_skill_id == 231
    assert cast(at_guildmate, row(138, 0, :target)).last_skill_id == nil
    assert cast(at_member, row(138, 0, :target)).last_skill_id == 138
  end

  test "Potion Pitcher reaches self and friendly monsters, while Kyrie also reaches enemies" do
    stub(Catalog, :by_id, fn
      231 -> {:ok, AmPotionpitcher.definition()}
      73 -> {:ok, PrKyrie.definition()}
    end)

    stub(Catalog, :active_module_for, fn _skill -> {:ok, FailingEffect} end)
    enemy = placed_player([])
    friend = placed_mob(x: 101, y: 100)
    caster = placed_mob(target_ref: {:player, enemy.character_id})

    at_friend = %{caster | target_ref: {:mob, friend.instance_id}}

    assert cast(caster, row(231, 0)).last_skill_id == 231
    assert cast(at_friend, row(231, 0, :target)).last_skill_id == 231
    assert cast(caster, row(231, 0, :target)).last_skill_id == nil
    assert cast(caster, row(73, 0, :target)).last_skill_id == 73
  end

  test "an interrupted cast keeps its skill as current skill" do
    caster = placed_mob([])

    {:ok, started} = CastingHandler.begin_cast(caster, row(@failing, 1_000), 0)
    {:reply, {:ok, _cancelled}, interrupted} = CastingHandler.handle_interrupt_cast(started)

    assert interrupted.last_skill_id == @failing
  end
end

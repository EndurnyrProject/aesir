defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectTaekwonNinjaGunslingerTest do
  @moduledoc """
  TaeKwon, Ninja and Gunslinger casts show their own effect with the result of
  the status start or end they make: a refused start shows a failed effect, a
  held stance shows the result of ending it, Running restarted after a walk
  delay shows its start from the runner's session, a monster casting
  Gatling Fever shows the one effect a player's cast shows, and Cracker shows
  its effect only on a player or monster target.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skills.Gunslinger.GsCracker
  alias Aesir.ZoneServer.Mmo.Skills.Gunslinger.GsGatlingfever
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjNen
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjUtsusemi
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkReadystorm
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillEffect{} = packet ->
      send(test_pid, {:effect, packet})
      :ok
    end)

    :ok
  end

  test "Nen and Cicada Skin Shed show their start result" do
    stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params ->
      {:error, :prevented}
    end)

    for module <- [NjNen, NjUtsusemi] do
      caster = player()
      id = caster.character_id
      definition = module.definition()

      assert {:ok, ^caster} = module.cast(caster, :self, 3, definition)

      assert_receive {:effect, effect}
      assert %SkillEffect{src_id: ^id, target_id: ^id, level: 3, result: 0} = effect
      assert effect.skill_id == definition.id
    end
  end

  test "a stance that is running shows the result of ending it" do
    caster = player()
    id = caster.character_id
    :ok = StatusStorage.apply_status(:player, id, :sc_readystorm)

    assert {:ok, ^caster} = TkReadystorm.cast(caster, :self, 1, TkReadystorm.definition())

    assert_receive {:effect, %SkillEffect{skill_id: 412, src_id: ^id, target_id: ^id} = effect}
    assert %{level: 1, result: 1} = effect
    refute StatusStorage.has_status?(:player, id, :sc_readystorm)
  end

  test "Running shows its start result from the caster's session" do
    stub(StatusInterpreter, :apply_status, fn :player, _id, :sc_run, _params ->
      {:error, :prevented}
    end)

    runner = player()
    id = runner.character_id

    assert {:noreply, _state} =
             MovementHandler.handle_resume_run(build(:session_state, game_state: runner))

    assert_receive {:effect, %SkillEffect{skill_id: 411, src_id: ^id, target_id: ^id} = effect}
    assert %{level: 0, result: 0} = effect
  end

  test "a monster casting Gatling Fever shows one effect" do
    mob = build(:mob_state, instance_id: System.unique_integer([:positive]))
    id = mob.instance_id
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    definition = GsGatlingfever.definition()

    assert {:ok, ^mob} = GsGatlingfever.mob_cast(mob, {:unit, :mob, id}, 2, definition, %{})

    assert_receive {:effect, %SkillEffect{skill_id: 517, src_id: ^id, target_id: ^id} = effect}
    assert %{level: 2, result: 1} = effect
    refute_receive {:effect, _second}
  end

  test "Cracker shows its effect only on a player or monster target" do
    caster = player()
    id = caster.character_id
    cell = {caster.x + 1, caster.y, caster.map_name}

    stub(TargetResolver, :resolve_target_position, fn
      {:mob, 2} -> {:ok, :mob, cell}
      {:homunculus, 3} -> {:ok, :homunculus, cell}
    end)

    stub(StatusInterpreter, :apply_status, fn _type, _id, :sc_stun, _params ->
      {:error, :resisted}
    end)

    definition = GsCracker.definition()

    assert {:ok, ^caster} = GsCracker.cast(caster, {:unit, {:homunculus, 3}}, 1, definition)
    refute_received {:effect, _homunculus}

    assert {:ok, ^caster} = GsCracker.cast(caster, {:unit, {:mob, 2}}, 1, definition)

    assert_received {:effect,
                     %SkillEffect{skill_id: 508, src_id: ^id, target_id: 2, level: 1, result: 1}}
  end

  defp player, do: build(:player_state, character_id: System.unique_integer([:positive]))
end

defmodule Aesir.ZoneServer.Integration.NinjaThrowZenyIntegrationTest do
  @moduledoc """
  Throw Zeny cast through packet ingress: the throw pays the damage it
  calculated, so a ranged throw through Safety Wall lands and pays, and a
  throw Pneuma blocks to 0 still pays. The spend shows in the caster's next
  state and is written with the cast's vitals.
  """

  use Aesir.ZoneServer.IntegrationCase

  import Mimic

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Factory
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillDamage
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlPneuma
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgSafetywall
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @map "prontera"
  @throw_zeny 526
  @mob_cell {153, 150}

  setup :set_mimic_from_context

  setup do
    stub(DamageShared, :roll, fn _min, max -> max - 1 end)

    ninja = start_ninja(10_000)
    mob = start_mob_session(map_name: @map, position: @mob_cell, hp: 50_000, max_hp: 50_000)
    on_exit(fn -> end_mob_session(mob) end)

    %{ninja: ninja, mob: mob}
  end

  test "a throw at a Safety Wall holder lands and pays the 1000 it deals",
       %{ninja: ninja, mob: mob} do
    {x, y} = @mob_cell

    assert {:ok, _caster} =
             MgSafetywall.cast(
               get_player_state(ninja.pid),
               {:ground, x, y},
               1,
               MgSafetywall.definition()
             )

    assert eventually(fn -> StatusStorage.has_status?(:mob, mob.unit_id, :sc_safetywall) end)
    hp = get_mob_state(mob.pid).hp
    flush_packets()

    throw_zeny(ninja, mob)

    assert_receive {:packet_sent, %SkillDamage{skill_id: @throw_zeny, damage: 1_000}, _}, 1_000
    assert eventually(fn -> get_player_state(ninja.pid).zeny == 9_000 end)
    assert eventually(fn -> get_mob_state(mob.pid).hp == hp - 1_000 end)
    assert eventually(fn -> Repo.get!(Character, ninja.character.id).zeny == 9_000 end)
  end

  test "a throw Pneuma blocks to 0 still pays the 1000 it calculated",
       %{ninja: ninja, mob: mob} do
    {x, y} = @mob_cell

    assert {:ok, _caster} =
             AlPneuma.cast(get_player_state(ninja.pid), {:ground, x, y}, 1, AlPneuma.definition())

    assert eventually(fn -> StatusStorage.has_status?(:mob, mob.unit_id, :sc_pneuma) end)
    hp = get_mob_state(mob.pid).hp

    throw_zeny(ninja, mob)

    assert eventually(fn -> get_player_state(ninja.pid).zeny == 9_000 end)
    assert get_mob_state(mob.pid).hp == hp
    assert eventually(fn -> Repo.get!(Character, ninja.character.id).zeny == 9_000 end)
  end

  defp throw_zeny(ninja, mob) do
    simulate_incoming_message(ninja.pid, %SkillCast{
      skill_id: @throw_zeny,
      level: 1,
      target_id: mob.unit_id
    })
  end

  defp start_ninja(zeny) do
    character =
      Factory.insert(:character,
        class: 25,
        base_level: 99,
        job_level: 50,
        int: 99,
        hp: 5_000,
        max_hp: 5_000,
        sp: 1_000,
        max_sp: 1_000,
        zeny: zeny,
        learned_skills: %{Integer.to_string(@throw_zeny) => 10},
        last_map: @map,
        last_x: 150,
        last_y: 150
      )

    session = start_player_session(character: character, map_name: @map, position: {150, 150})
    on_exit(fn -> end_player_session(session) end)
    session
  end
end

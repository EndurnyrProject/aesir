defmodule Aesir.ZoneServer.Integration.NinjaHuumaSplitIntegrationTest do
  @moduledoc "Exercises pre-renewal Throw Huuma Shuriken from packet ingress to mob HP loss."

  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations

  @moduletag :capture_log
  @moduletag integration_re: false, game_mode: :pre_renewal

  @ninja 25
  @huuma 525
  @wing_shuriken 13_300
  @both_hands 34
  @mob_hp 2_000

  setup :set_mimic_from_context

  test "divides the weapon base among the three enemies around the primary before scaling" do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)

    character =
      insert(:character,
        class: @ninja,
        base_level: 65,
        str: 4,
        dex: 99,
        sp: 100,
        learned_skills: %{Integer.to_string(@huuma) => 5}
      )

    insert(:inventory_item, character: character, nameid: @wing_shuriken, equip: @both_hands)

    caster =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    mobs =
      for position <- [{153, 150}, {153, 149}, {153, 151}] do
        start_mob_session(position: position, max_hp: @mob_hp, vit: 0, luk: 0)
      end

    [primary | _] = mobs

    simulate_incoming_message(caster.pid, %SkillCast{
      skill_id: @huuma,
      level: 5,
      target_id: primary.unit_id
    })

    assert_eventually(fn -> Enum.all?(mobs, &(get_mob_state(&1.pid).hp < @mob_hp)) end)

    # DEX 97 after gear caps the weapon roll at 150; status ATK adds 23.
    # Base 173 / 3 becomes 57, then 513 at 900%, 487 after DEF, and 485 after five-hit flooring.
    assert Enum.map(mobs, &(@mob_hp - get_mob_state(&1.pid).hp)) == [485, 485, 485]
  end
end

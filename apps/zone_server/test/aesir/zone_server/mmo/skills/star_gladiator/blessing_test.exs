defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.BlessingTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Blessing
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  test "the common rate is added before rounding each share and pooling a party" do
    stub(Broadcast, :to_in_range, fn _, _, _, _, _ -> :ok end)
    stub(Coordinator, :mob_died, fn _, _, _ -> :ok end)
    stub(Config, :exp_bonus_attacker, fn -> 0 end)
    stub(Config, :party_even_share_bonus, fn -> 0 end)
    mob = build(:mob_state, instance_id: 7001, mob_id: 1002, map_name: "prontera", hp: 100)
    mob = %{mob | mob_data: %{mob.mob_data | base_exp: 7, job_exp: 0, level: 50, hp: 100}}

    [leader, member] = for _ <- 1..2, do: System.unique_integer([:positive])

    members =
      for id <- [leader, member], into: %{} do
        player =
          build(:player_state,
            character_id: id,
            party_id: 10,
            map_name: "prontera",
            stats: %{
              current_state: %{hp: 100},
              progression: %{base_level: 50, learned_skills: %{440 => 1}}
            }
          )

        UnitRegistry.register_player(player, self())
        DirectoryHelpers.receive_as(id)
        {id, Member.new(id, "Char#{id}", 50, true, "prontera")}
      end

    party = %PartyState{
      party_id: 10,
      name: "Party",
      leader_char_id: leader,
      exp_share: true,
      item_pickup_share: false,
      members: members
    }

    stub(PartyManager, :get, fn 10 -> {:ok, party} end)
    StatusStorage.apply_status(:mob, 7001, :sc_richmankim, val1: 1)
    StatusStorage.apply_status(:player, member, :sc_miracle, duration: 60_000)
    {:noreply, hit} = CombatHandler.handle_apply_damage(51, {:player, leader}, mob)
    {:noreply, dead} = CombatHandler.handle_apply_damage(49, {:player, member}, hit)
    assert dead.is_dead
    # 7 at 120% gives 4 + 4. At 156% it gives 5 + 5. Rounding the pool first loses one.
    amount = if GameMode.mode() == :renewal, do: 4, else: 5
    for _ <- 1..2, do: assert_receive({:progression, {:mob_kill_exp, ^amount, 0, _, _}})
  end

  test "only the first eligible match grants a bonus, even when it overlaps Star" do
    player =
      build(:player_state,
        star_gladiator: %StarGladiator{hate_sun: 1002, hate_moon: 1002, hate_star: 1002},
        stats: %{progression: %{learned_skills: %{438 => 5, 439 => 2, 440 => 5}}}
      )

    UnitRegistry.register_player(player, self())
    id = player.character_id
    source = {:player, id}
    assert Blessing.rate(source, 1002, ~D[2025-01-05]) == 20
    assert Blessing.rate(source, 1002, ~D[2025-01-10]) == 50
    assert Blessing.rate(source, 1003, ~D[2025-01-10]) == 0
    StatusStorage.apply_status(:player, id, :sc_miracle, duration: 60_000)
    assert Blessing.rate(source, 1003, ~D[2025-01-01]) == 100

    for other <- [nil, {:player, id + 1}, {:mob, id}, {:homunculus, id}],
        do: assert(Blessing.rate(other, 1002) == 0)
  end
end

defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.FriendTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoCombofinish
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkCounter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry
  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    members = Map.new(1..9, &{&1, Member.new(&1, "Ally", 60, true, "prontera")})

    party = %State{
      party_id: 7,
      name: "Party",
      leader_char_id: 1,
      exp_share: false,
      item_pickup_share: false,
      members: members
    }

    stub(Manager, :get, fn 7 -> {:ok, party} end)
    stub(Combat, :execute_skill_attack, fn _, _, _ -> :ok end)
    :ok
  end

  test "Counter Kick reaches only present Monks with Triple Attack on this map" do
    caster = player(1, 4047, %{442 => 2})
    player(2, 15, %{263 => 1})
    player(3, 4016, %{263 => 10})
    player(4, 15, %{})
    player(5, 1, %{263 => 2})
    player(6, 15, %{263 => 2}, map: "izlude")
    player(7, 15, %{263 => 2}, party: 8)
    player(8, 15, %{263 => 2}, detached: true)
    assert {:ok, _} = TkCounter.cast(caster, {:unit, 100}, 1, TkCounter.definition())
    for id <- [2, 3], do: assert(%{val1: 263, val2: 150} = grant(id))
    for id <- 4..9, do: refute(grant(id))
  end

  test "Raging Thrust uses each ready Gladiator's level" do
    monk = player(1, 15, %{263 => 5})

    for id <- 2..4 do
      player(id, 4047, %{442 => id - 1})
      StatusStorage.apply_status(:player, id, :sc_readycounter, val1: 1)
    end

    player(5, 4047, %{442 => 3})
    player(6, 4047, %{})
    StatusStorage.apply_status(:player, 6, :sc_readycounter, val1: 1)
    assert {:ok, _} = MoCombofinish.cast(monk, {:unit, 100}, 1, MoCombofinish.definition())
    assert %{val1: 419, val2: 100} = grant(2)
    assert %{val1: 419, val2: 150} = grant(3)
    assert %{val1: 419, val2: 200} = grant(4)
    refute grant(5)
    refute grant(6)
  end

  defp grant(id), do: StatusStorage.get_status(:player, id, :sc_skillrate_up)

  defp player(id, job, skills, opts \\ []) do
    map = opts[:map] || "prontera"

    player =
      build(:player_state,
        character_id: id,
        map_name: map,
        party_id: opts[:party] || 7,
        stats: %{
          combat_stats: %CombatStats{},
          progression: %{job_id: job, learned_skills: skills}
        }
      )

    UnitRegistry.register_player(player, self())
    unless opts[:detached], do: SpatialIndex.add_unit(:player, id, 10, 10, map)
    player
  end
end

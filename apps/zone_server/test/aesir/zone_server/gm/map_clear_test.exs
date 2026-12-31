defmodule Aesir.ZoneServer.Gm.MapClearTest do
  use ExUnit.Case, async: false
  use Mimic
  alias Aesir.ZoneServer.Gm.Commands.KillMonster
  alias Aesir.ZoneServer.Gm.Commands.KillMonster2
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  setup :set_mimic_from_context

  test "Event Manager may suppress rewards but cannot generate them" do
    {:ok, group} = Groups.fetch(4)
    refute Groups.allowed?(group, KillMonster.name(), :command)
    assert Groups.allowed?(group, KillMonster2.name(), :command)
  end

  test "lost clear reply never clears twice" do
    parent = self()

    stub(MobSupervisor, :get_mob_processes, fn map ->
      send(parent, {:enumerated, map})

      [
        spawn(fn ->
          receive do
            {:"$gen_call", _, {:combat, {:clear_on_map, ^map, policy}}} ->
              send(parent, {:cleared, map, policy})
          end
        end)
      ]
    end)

    for args <- [[], ["missingmap"]] do
      :ok = KillMonster2.execute(args, %{game_state: %{map_name: "prontera"}})
      assert_receive {:enumerated, "prontera"}, 1000
      assert_receive {:cleared, "prontera", :suppress_rewards}, 1000
      assert_receive {:send, :world, {:chat_notice, %{kind: :ERROR, text: text}}}, 1000
      assert text =~ "unconfirmed: 1"
      refute_received {:enumerated, _}
    end
  end
end

defmodule Aesir.ZoneServer.Script.DslCastleTest do
  @moduledoc """
  Covers the Task 9 castle DSL surface: castle identity/ownership/economy
  reads (`castle_at/1`, `castle_name/2`, `castle_owner/2`, `castle_economy/2`,
  `castle_invest_cost/3`), guild leadership (`is_guild_leader/2`), the
  investment effect (`castle_invest/3`) which routes through
  `Economy.invest/3` and halts the ctx on rejection, the guardian slot
  ops (`castle_guardians/2`, `castle_guardian_hire_check/3`,
  `castle_hire_guardian/3`) which route through `Guardians`, and the Kafra
  ops (`castle_kafra_hired?/2`, `castle_kafra_hire_check/2`,
  `castle_hire_kafra/2`, `castle_fire_kafra/2`) which route through
  `Services`.
  """

  use ExUnit.Case, async: false
  use Mimic

  @moduletag :capture_log

  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Economy
  alias Aesir.ZoneServer.Mmo.Woe.Persistence
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = CastleStore.init()
    stub(Persistence, :persist_economy, fn _castle_id, _state -> :ok end)
    stub(Persistence, :persist_guardians, fn _castle_id, _guardians -> :ok end)
    stub(Persistence, :persist_kafra, fn _castle_id, _hired? -> :ok end)
    :ok
  end

  defp first_castle, do: CastleDb.all() |> hd()

  defp row(guild_id, overrides \\ %{}) do
    Map.merge(
      %{guild_id: guild_id, economy: 0, defense: 0, invested_economy: 0, invested_defense: 0},
      overrides
    )
  end

  defp researched_guild(id),
    do: %GuildState{guild_id: id, name: "G", master_char_id: 1, learned_skills: %{10_002 => 1}}

  defp contracted_guild(id),
    do: %GuildState{guild_id: id, name: "G", master_char_id: 1, learned_skills: %{10_001 => 1}}

  describe "castle_at/1" do
    test "returns the castle id on a castle map" do
      castle = first_castle()
      ctx = build_ctx(map_name: castle.map)

      assert Dsl.castle_at(ctx) == castle.id
    end

    test "returns nil on a non-castle map" do
      ctx = build_ctx(map_name: "prontera")

      assert Dsl.castle_at(ctx) == nil
    end

    test "ends the script on a detached ctx" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.castle_at(detached_ctx()))
    end
  end

  describe "castle_name/2" do
    test "returns the castle's display name" do
      castle = first_castle()

      assert Dsl.castle_name(build_ctx(), castle.id) == castle.name
    end
  end

  describe "castle_owner/2" do
    test "nil when unowned" do
      castle = first_castle()

      assert Dsl.castle_owner(build_ctx(), castle.id) == nil
    end

    test "the owning guild id once hydrated" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(7)})

      assert Dsl.castle_owner(build_ctx(), castle.id) == 7
    end
  end

  describe "castle_economy/2" do
    test "returns the castle's economy state" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(7, %{economy: 12, defense: 3})})

      assert Dsl.castle_economy(build_ctx(), castle.id) == %{
               economy: 12,
               defense: 3,
               invested_economy: 0,
               invested_defense: 0
             }
    end
  end

  describe "castle_invest_cost/3" do
    test "matches Economy.invest_cost/3 for the castle's current level" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(7, %{economy: 6, invested_economy: 1})})

      assert Dsl.castle_invest_cost(build_ctx(), castle.id, :economy) ==
               Economy.invest_cost(:economy, 6, 1)
    end
  end

  describe "castle_data/3" do
    setup do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(7, %{economy: 12, defense: 3})})
      {:ok, castle: castle}
    end

    test "reads the owner guild id and the economy counters by CD_ index", %{castle: castle} do
      ctx = build_ctx()

      assert Dsl.castle_data(ctx, castle.map, 1) == 7
      assert Dsl.castle_data(ctx, castle.map, 2) == 12
      assert Dsl.castle_data(ctx, castle.map, 3) == 3
      assert Dsl.castle_data(ctx, castle.map, 4) == 0
      assert Dsl.castle_data(ctx, castle.map, 5) == 0
    end

    test "reads 0 for the owner and the Kafra flag of an unowned castle", %{castle: castle} do
      :ok = CastleStore.hydrate(%{castle.id => row(0)})

      assert Dsl.castle_data(build_ctx(), castle.map, 1) == 0
      assert Dsl.castle_data(build_ctx(), castle.map, 9) == 0
    end

    test "reads 1 for a hired Kafra and a filled guardian slot", %{castle: castle} do
      :ok = CastleStore.put_kafra(castle.id, true)
      :ok = CastleStore.put_guardians(castle.id, [0, 3])
      ctx = build_ctx()

      assert Dsl.castle_data(ctx, castle.map, 9) == 1
      assert Dsl.castle_data(ctx, castle.map, 10) == 1
      assert Dsl.castle_data(ctx, castle.map, 11) == 0
      assert Dsl.castle_data(ctx, castle.map, 13) == 1
      assert Dsl.castle_data(ctx, castle.map, 17) == 0
    end

    test "reads 0 for the unused timers, an unknown index and an unknown castle" do
      ctx = build_ctx()

      for index <- [0, 6, 7, 8, 18, 99] do
        assert Dsl.castle_data(ctx, "aldeg_cas01", index) == 0
      end

      assert Dsl.castle_data(ctx, "prontera", 1) == 0
    end
  end

  describe "is_guild_leader/2" do
    test "1 for the guild's master char id" do
      stub(GuildManager, :get, fn 5 ->
        {:ok, %GuildState{guild_id: 5, name: "G", master_char_id: 42}}
      end)

      assert Dsl.is_guild_leader(build_ctx(char_id: 42), 5) == 1
    end

    test "0 for a non-master char id" do
      stub(GuildManager, :get, fn 5 ->
        {:ok, %GuildState{guild_id: 5, name: "G", master_char_id: 42}}
      end)

      assert Dsl.is_guild_leader(build_ctx(char_id: 43), 5) == 0
    end

    test "0 when the guild is unknown" do
      stub(GuildManager, :get, fn 999 -> {:error, :not_found} end)

      assert Dsl.is_guild_leader(build_ctx(char_id: 42), 999) == 0
    end

    test "the nullary form reads the attached player's own guild" do
      stub(GuildManager, :get, fn 5 ->
        {:ok, %GuildState{guild_id: 5, name: "G", master_char_id: 42}}
      end)

      assert Dsl.is_guild_leader(build_ctx(char_id: 42, guild_id: 5)) == 1
      assert Dsl.is_guild_leader(build_ctx(char_id: 43, guild_id: 5)) == 0
    end

    test "0 with no attached player" do
      stub(GuildManager, :get, fn 0 -> {:error, :not_found} end)

      assert Dsl.is_guild_leader(detached_ctx()) == 0
    end
  end

  describe "castle_invest/3" do
    test "ends the script with :not_owner for a non-owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 2)

      assert {:script_end, %{status: {:error, :not_owner}}} =
               catch_throw(Dsl.castle_invest(ctx, castle.id, :economy))
    end

    test "leaves the ctx status ok and increments the counter for the owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 1)

      result = Dsl.castle_invest(ctx, castle.id, :economy)

      assert result.status == :ok
      assert CastleStore.economy(castle.id).invested_economy == 1
    end

    test "ends the script with :no_player on a detached ctx" do
      castle = first_castle()

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.castle_invest(detached_ctx(), castle.id, :economy))
    end
  end

  describe "castle_guardians/2" do
    test "returns eight entries in slot order, hired? true for the seeded slots" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      :ok = CastleStore.put_guardians(castle.id, [1, 4])

      result = Dsl.castle_guardians(build_ctx(), castle.id)

      assert Enum.map(result, & &1.slot) == Enum.to_list(0..7)
      assert Enum.map(result, & &1.type) == Enum.map(castle.guardians, & &1.type)
      assert Enum.map(result, & &1.hired?) == Enum.map(0..7, &(&1 in [1, 4]))
    end
  end

  describe "castle_guardian_hire_check/3" do
    test "ends the script on a detached ctx" do
      castle = first_castle()

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.castle_guardian_hire_check(detached_ctx(), castle.id, 0))
    end

    test "returns :not_owner for a non-owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 2)

      assert Dsl.castle_guardian_hire_check(ctx, castle.id, 0) == {:error, :not_owner}
    end
  end

  describe "castle_hire_guardian/3" do
    test "ends the script with :not_owner for a non-owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 2)

      assert {:script_end, %{status: {:error, :not_owner}}} =
               catch_throw(Dsl.castle_hire_guardian(ctx, castle.id, 0))
    end

    test "leaves the ctx status ok and hires the slot for the owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      stub(GuildManager, :get, fn 1 -> {:ok, researched_guild(1)} end)
      ctx = build_ctx(guild_id: 1)

      result = Dsl.castle_hire_guardian(ctx, castle.id, 3)

      assert result.status == :ok
      assert 3 in CastleStore.guardians(castle.id)
    end

    test "passes a halted ctx through untouched" do
      castle = first_castle()
      ctx = %{build_ctx() | status: {:error, :some_reason}}

      assert Dsl.castle_hire_guardian(ctx, castle.id, 0) == ctx
    end
  end

  describe "castle_kafra_hired?/2" do
    test "reflects the castle store flag" do
      castle = first_castle()

      refute Dsl.castle_kafra_hired?(build_ctx(), castle.id)

      :ok = CastleStore.put_kafra(castle.id, true)

      assert Dsl.castle_kafra_hired?(build_ctx(), castle.id)
    end
  end

  describe "castle_kafra_hire_check/2" do
    test "ends the script on a detached ctx" do
      castle = first_castle()

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.castle_kafra_hire_check(detached_ctx(), castle.id))
    end

    test "returns :not_owner for a non-owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 2)

      assert Dsl.castle_kafra_hire_check(ctx, castle.id) == {:error, :not_owner}
    end
  end

  describe "castle_hire_kafra/2" do
    test "ends the script with :not_owner for a non-owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 2)

      assert {:script_end, %{status: {:error, :not_owner}}} =
               catch_throw(Dsl.castle_hire_kafra(ctx, castle.id))
    end

    test "ends the script with :contract_required without the Kafra Contract skill" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      stub(GuildManager, :get, fn 1 -> {:ok, researched_guild(1)} end)
      ctx = build_ctx(guild_id: 1)

      assert {:script_end, %{status: {:error, :contract_required}}} =
               catch_throw(Dsl.castle_hire_kafra(ctx, castle.id))
    end

    test "ends the script with :already_hired when already hired" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      stub(GuildManager, :get, fn 1 -> {:ok, contracted_guild(1)} end)
      :ok = CastleStore.put_kafra(castle.id, true)
      ctx = build_ctx(guild_id: 1)

      assert {:script_end, %{status: {:error, :already_hired}}} =
               catch_throw(Dsl.castle_hire_kafra(ctx, castle.id))
    end

    test "leaves the ctx status ok and hires the Kafra for the owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      stub(GuildManager, :get, fn 1 -> {:ok, contracted_guild(1)} end)
      ctx = build_ctx(guild_id: 1)

      result = Dsl.castle_hire_kafra(ctx, castle.id)

      assert result.status == :ok
      assert CastleStore.kafra?(castle.id)
    end

    test "ends the script with :no_player on a detached ctx" do
      castle = first_castle()

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.castle_hire_kafra(detached_ctx(), castle.id))
    end

    test "passes a halted ctx through untouched" do
      castle = first_castle()
      ctx = %{build_ctx() | status: {:error, :some_reason}}

      assert Dsl.castle_hire_kafra(ctx, castle.id) == ctx
    end
  end

  describe "castle_fire_kafra/2" do
    test "ends the script with :not_owner for a non-owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 2)

      assert {:script_end, %{status: {:error, :not_owner}}} =
               catch_throw(Dsl.castle_fire_kafra(ctx, castle.id))
    end

    test "ends the script with :not_hired when not hired" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      ctx = build_ctx(guild_id: 1)

      assert {:script_end, %{status: {:error, :not_hired}}} =
               catch_throw(Dsl.castle_fire_kafra(ctx, castle.id))
    end

    test "leaves the ctx status ok and fires the Kafra for the owner" do
      castle = first_castle()
      :ok = CastleStore.hydrate(%{castle.id => row(1)})
      :ok = CastleStore.put_kafra(castle.id, true)
      ctx = build_ctx(guild_id: 1)

      result = Dsl.castle_fire_kafra(ctx, castle.id)

      assert result.status == :ok
      refute CastleStore.kafra?(castle.id)
    end

    test "ends the script with :no_player on a detached ctx" do
      castle = first_castle()

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.castle_fire_kafra(detached_ctx(), castle.id))
    end

    test "passes a halted ctx through untouched" do
      castle = first_castle()
      ctx = %{build_ctx() | status: {:error, :some_reason}}

      assert Dsl.castle_fire_kafra(ctx, castle.id) == ctx
    end
  end

  defp build_ctx(opts \\ []) do
    %Ctx{
      char_id: Keyword.get(opts, :char_id, 1),
      account_id: 100,
      connection_pid: self(),
      game_state: build_game_state(opts),
      source: {:npc, :test_npc}
    }
  end

  defp detached_ctx do
    %Ctx{
      char_id: nil,
      account_id: nil,
      connection_pid: nil,
      game_state: nil,
      source: {:npc, :test_npc}
    }
  end

  defp build_game_state(opts) do
    %PlayerState{
      character_id: Keyword.get(opts, :char_id, 1),
      account_id: 100,
      map_name: Keyword.get(opts, :map_name, "prontera"),
      guild_id: Keyword.get(opts, :guild_id, 0)
    }
  end
end

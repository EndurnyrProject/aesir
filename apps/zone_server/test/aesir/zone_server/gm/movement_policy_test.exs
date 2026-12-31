defmodule Aesir.ZoneServer.Gm.MovementPolicyTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.TestEtsSetup
  alias Aesir.Commons.Auth
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Gm.Movement
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  setup :set_mimic_from_context
  setup :setup_ets_tables
  @dest {"geffen", 10, 10}
  test "rank protects against recall only, override cannot move dead jumpers" do
    {:ok, gm} = Groups.fetch(4)
    stub(Auth, :get_account, fn _ -> %{group_id: 99} end)
    p = %PlayerState{account_id: 42, map_name: "prontera", action_state: :idle}
    assert {:error, :higher_rank} = Movement.check(:recall, gm, p, @dest)
    assert :ok = Movement.check(:jump, gm, p, @dest)
    assert {:error, :dead} = Movement.check(:jump, gm, %{p | action_state: :dead}, @dest)
  end

  test "both restrictions are live, and equal rank can move except to the same cell" do
    {:ok, gm} = Groups.fetch(4)
    stub(Auth, :get_account, fn _ -> %{group_id: 4} end)
    p = %PlayerState{account_id: 42, map_name: "prontera", x: 10, y: 10}
    :ok = MapFlags.set_runtime("geffen", :nowarpto, true)
    :ok = MapFlags.set_runtime("prontera", :nowarp, true)
    ordinary = %{gm | any_warp: false}
    assert {:error, :nowarpto} = Movement.check(:recall, ordinary, p, @dest)
    assert :ok = Movement.check(:recall, gm, p, @dest)
    assert {:error, :same_cell} = Movement.check(:recall, gm, p, {"prontera", 10, 10})
    MapFlags.clear_runtime("geffen", :nowarpto)
    assert {:error, :nowarp} = Movement.check(:recall, ordinary, p, @dest)
  end
end

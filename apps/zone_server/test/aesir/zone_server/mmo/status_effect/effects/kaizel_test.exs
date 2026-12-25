defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.KaizelTest do
  @moduledoc """
  Kaizel: the share of max HP it holds per level, its life across a logout, and
  its skill's cast time and forbidden maps.
  """
  use Aesir.DataCase, async: false

  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Mechanics.CastTime.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.CastTime.Renewal
  alias Aesir.ZoneServer.Mmo.Skill.NoCast
  alias Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKaizel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  setup :setup_ets_tables

  test "a logout saves it and the login brings back its level and revival share" do
    character = character()
    id = character.id
    player = PlayerState.new(character)
    :ok = UnitRegistry.register_player(player, self())

    :ok = Interpreter.apply_status(:player, id, :sc_kaizel, val1: 6, duration: 1_800_000)
    :ok = StatusPersistence.save_statuses(id)
    :ok = StatusStorage.clear_unit_statuses(:player, id)

    StatusPersistence.restore_on_spawn(%{game_state: player, connection_pid: self()})

    assert %{val1: 6, val2: 60} = StatusStorage.get_status(:player, id, :sc_kaizel)
  end

  test "DEX and INT do not shorten the cast" do
    stats = %{dex: 150, int: 120}

    assert Renewal.compute(SlKaizel.definition(:renewal), 1, stats) ==
             %{fixed: 900, variable: 3_600, total: 4_500}

    assert %{total: 1_500} = PreRenewal.compute(SlKaizel.definition(:pre_renewal), 7, stats)
  end

  test "renewal refuses it on GvG and battleground maps, classic nowhere" do
    :ok = MapFlags.set_runtime("kaizel_gvg", :gvg, true)
    :ok = MapFlags.set_runtime("kaizel_bg", :battleground, true)

    refused =
      for map <- ["kaizel_gvg", "kaizel_bg", "kaizel_field"], NoCast.refused?(462, map), do: map

    assert refused ==
             if(GameMode.mode() == :renewal, do: ["kaizel_gvg", "kaizel_bg"], else: [])
  end

  defp character do
    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        userid: "kaizeluser",
        user_pass: "password",
        sex: "M",
        email: "kaizel@example.com"
      })
      |> Repo.insert()

    {:ok, character} =
      %{account_id: account.id, char_num: 0, name: "KaizelChar", class: 0}
      |> Map.merge(%{str: 5, agi: 5, vit: 5, int: 5, dex: 5, luk: 5})
      |> Map.merge(%{hp: 100, max_hp: 150, sp: 50, max_sp: 75, base_exp: 0, job_exp: 0})
      |> Map.merge(%{last_map: "prontera.gat", last_x: 100, last_y: 200})
      |> Character.new()
      |> Repo.insert()

    character
  end
end

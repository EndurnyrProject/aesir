defmodule Aesir.ZoneServer.Mmo.ItemManagement.ItemCacheShapeTest do
  @moduledoc "Pins the serialized item struct keys to each item cache version."
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.Loader

  @cache_shapes %{
    "items_v9.etf" =>
      ~w(aegis_name armor_level attack attack_element bind_on_equip buy classes dead_branch
         defense equip_level_max equip_level_min gender id jobs locations magic_attack name
         no_cart no_consume no_guild_storage no_storage no_trade no_use_sitting on_equip
         on_unequip on_use range refineable sell slots stack_limit subtype trade_override
         type use_override view weapon_level weight)a,
    "items_v10.etf" =>
      ~w(aegis_name armor_level attack attack_element bind_on_equip buy classes dead_branch
         defense equip_level_max equip_level_min gender id jobs locations magic_attack name
         no_cart no_consume no_guild_storage no_storage no_trade no_use_sitting on_equip
         on_put_on on_unequip on_use range refineable sell slots stack_limit subtype
         trade_override type use_override view weapon_level weight)a
  }

  test "the item cache version matches the ItemDefinition struct keys" do
    source = Loader.module_info(:compile)[:source]
    ast = source |> File.read!() |> Code.string_to_quoted!()

    {_, [version]} =
      Macro.prewalk(ast, [], fn
        {:@, _, [{:cache_file, _, [name]}]} = node, names -> {node, [name | names]}
        node, names -> {node, names}
      end)

    keys = ItemDefinition |> struct() |> Map.from_struct() |> Map.keys() |> Enum.sort()

    assert Map.get(@cache_shapes, version) == keys,
           "ItemDefinition keys do not match #{version}; bump the cache version and pin its keys"
  end
end

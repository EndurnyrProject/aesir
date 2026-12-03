defmodule Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.ResolverCompletenessTest do
  @moduledoc """
  Guards the same-commit rule (architecture 4.1): a resolved status symbol with
  no registered effect module resolves at transpile time but fails at runtime
  with `{:error, :unknown_status}`. Every value in the resolver's `@statuses`
  map must have a registered `StatusEffect.Registry` definition.
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.Resolver
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry

  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  test "every resolved status symbol has a registered Registry definition" do
    missing =
      for {symbol, status_id} <- Resolver.statuses(),
          is_nil(Registry.get_definition(status_id)),
          do: {symbol, status_id}

    assert missing == [],
           "resolver symbols with no registered effect module: #{inspect(missing)}"
  end

  # Aesir-only bookkeeping: statuses with no reference status a script could name.
  @unnamed_by_scripts [
    :sc_arcane_charge,
    :sc_devoted_by,
    :sc_falcon,
    :sc_gangsterparadise,
    :sc_guild_aura_source,
    :sc_intimidate,
    :sc_riding,
    :sc_soulchange_marker
  ]

  test "every registered status a script can name resolves from a status symbol" do
    resolvable = Resolver.statuses() |> Map.values() |> MapSet.new()

    unnamed =
      for module <- Effects.all(),
          %{id: id} = metadata = module.metadata(),
          id not in @unnamed_by_scripts,
          not MapSet.member?(resolvable, metadata.reference_status || id),
          do: id

    assert unnamed == [], "registered statuses no SC_ symbol resolves to: #{inspect(unnamed)}"
  end

  test "every resolved Eff_ symbol has a registered Registry definition" do
    missing =
      for {symbol, status_id} <- Resolver.effs(),
          is_nil(Registry.get_definition(status_id)),
          do: {symbol, status_id}

    assert missing == [],
           "resolver Eff_ symbols with no registered effect module: #{inspect(missing)}"
  end
end

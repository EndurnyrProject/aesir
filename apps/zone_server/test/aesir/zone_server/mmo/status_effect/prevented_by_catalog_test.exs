defmodule Aesir.ZoneServer.Mmo.StatusEffect.PreventedByCatalogTest do
  @moduledoc "Checks that each prevention reference points to a registered status."
  use ExUnit.Case, async: true

  alias Aesir.TestEtsSetup
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry

  # This list only shrinks as statuses land or incorrect references are corrected.
  @allowed [
             sc_berserk: ~w(sc__bloodylust sc_saturdaynightfever)a,
             sc_bleeding: ~w(sc_inspiration sc_protection sc_refresh)a,
             sc_blind: ~w(sc_fear sc_gvg_blind sc_inspiration sc_protection sc_refresh)a,
             sc_confusion: ~w(sc_inspiration sc_protection sc_refresh)a,
             sc_curse: ~w(sc_gvg_curse sc_inspiration sc_protection sc_refresh)a,
             sc_dpoison: ~w(sc_inspiration sc_refresh)a,
             sc_freeze:
               ~w(sc_burning sc_gvg_freez sc_inspiration sc_protection sc_refresh sc_warmer sc_whiteimprison)a,
             sc_hallucination: ~w(sc_inspiration)a,
             sc_madnesscancel: ~w(sc_heat_barrel sc_p_alter)a,
             sc_poison: ~w(sc_inspiration sc_protection sc_refresh)a,
             sc_silence: ~w(sc_gvg_silence sc_inspiration sc_protection sc_refresh)a,
             sc_sleep: ~w(sc_gvg_sleep sc_inspiration sc_protection sc_refresh)a,
             sc_spirit: ~w(sc_soulfairy sc_soulfalcon sc_soulgolem sc_soulshadow)a,
             sc_stone:
               ~w(sc_burning sc_gvg_stone sc_inspiration sc_power_of_gaia sc_protection sc_refresh sc_whiteimprison)a,
             sc_stonewait: ~w(sc_burning sc_whiteimprison)a,
             sc_stun: ~w(sc_gvg_stun sc_inspiration sc_protection sc_refresh)a
           ]
           |> Enum.flat_map(fn {owner, targets} -> Enum.map(targets, &{owner, &1}) end)

  test "every prevented_by reference resolves in the status registry" do
    TestEtsSetup.setup_ets_tables(%{})

    missing =
      for module <- Effects.all(),
          target <- module.metadata().prevented_by,
          is_nil(Registry.get_definition(target)),
          do: {module.id(), target}

    unexpected = Enum.sort(missing) -- @allowed

    assert unexpected == [], "unregistered prevented_by references: #{inspect(unexpected)}"
  end
end

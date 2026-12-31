defmodule Aesir.ZoneServer.Mmo.StatusEffect.StateCatalogTest do
  @moduledoc """
  Pins what every implemented status refuses its holder, in the active mode, to
  the reference status database's States, from the checked-in extract
  `test/support/fixtures/status_states.tsv`.

  Each state maps to the one definition key the engine reads for it. A
  conditional (`Cond`) state is decided by entry-dependent rules, so its key may
  or may not be declared. A key with no state behind it must come from a rule
  the reference applies in code rather than in its status database
  (`@code_rules`). A plain NoCast refuses starting every skill, so its status
  exempts none, except a performance: its list holds the skills allowed while
  performing, which the reference checks apart from NoCast, at completion and
  for an item's cast. A variant of a split reference status is checked against
  that status' row; engine-only statuses and variants granted only in the other
  mode are skipped.
  """
  use ExUnit.Case, async: true

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects

  @extract Path.expand("../../../../support/fixtures/status_states.tsv", __DIR__)
  @external_resource @extract

  # NoDropItem has no reader: players cannot drop items yet. A drop request must
  # add a flag for it here.
  @state_keys %{
    "NoWarp" => {:flags, :no_warp},
    "NoMove" => {:properties, :prevents_movement},
    "NoAttack" => {:properties, :prevents_attack},
    "NoCast" => {:properties, :prevents_skills},
    "NoChat" => {:properties, :prevents_chat},
    "NoConsumeItem" => {:properties, :prevents_items},
    "NoEquipItem" => {:properties, :prevents_equip_change},
    "NoUnEquipItem" => {:properties, :prevents_equip_change},
    "NoPickItem" => {:flags, :no_pick_item},
    "NoInteract" => {:flags, :no_interact},
    "NoDeathPenalty" => {:calc_flags, :no_death_penalty},
    "NoDropItem" => :unread
  }

  @keys @state_keys |> Map.values() |> Enum.reject(&(&1 == :unread)) |> Enum.uniq()

  # Refusals the reference applies in code, by mode.
  @code_rules %{
    renewal: %{
      # Only the Root follow-ups, Play Dead itself and Battle Chant itself.
      sc_bladestop: [{:properties, :prevents_skills}],
      sc_trickdead: [{:properties, :prevents_skills}],
      sc_gospel: [{:properties, :prevents_skills}],
      # Chase Walk refuses every attack (its option bit refuses the skills).
      sc_chasewalk: [{:properties, :prevents_attack}],
      # Only Special Singer.
      sc_ensemblefatigue: [{:properties, :prevents_skills}]
    },
    pre_renewal: %{
      sc_bladestop: [{:properties, :prevents_skills}],
      sc_trickdead: [{:properties, :prevents_skills}],
      sc_gospel: [{:properties, :prevents_skills}],
      sc_chasewalk: [{:properties, :prevents_attack}],
      # Only Adaptation; only the skills allowed while performing.
      sc_rokisweil: [{:properties, :prevents_skills}],
      sc_dancing: [{:properties, :prevents_skills}],
      # Only the Basilica caster's own Basilica.
      sc_basilica: [{:properties, :prevents_skills}],
      sc_basilica_caster: [{:properties, :prevents_skills}]
    }
  }

  # Variants of a split reference status that are granted only in the other mode.
  @other_mode_variants %{
    renewal: [:sc_basilica, :sc_basilica_caster],
    pre_renewal: [:sc_basilica_buff]
  }

  test "every implemented status refuses exactly the reference's States" do
    rows = rows()
    code_rules = Map.fetch!(@code_rules, GameMode.mode())
    other_mode = Map.fetch!(@other_mode_variants, GameMode.mode())

    mismatches =
      for module <- Effects.all(),
          metadata = module.metadata(),
          not metadata.engine_only,
          module.id() not in other_mode,
          row = Map.get(rows, metadata.reference_status || module.id(), :missing),
          row != :absent,
          mismatch = mismatch(metadata, row, Map.get(code_rules, module.id(), [])),
          mismatch != nil,
          do: {module.id(), mismatch}

    assert mismatches == []
  end

  defp mismatch(_metadata, :missing, _code_rules), do: :no_extract_row

  defp mismatch(metadata, {plain, conditional}, code_rules) do
    case Enum.reject(plain ++ conditional, &Map.has_key?(@state_keys, &1)) do
      [] -> compare(metadata, plain, conditional, code_rules)
      unmapped -> {:unmapped_states, unmapped}
    end
  end

  defp compare(metadata, plain, conditional, code_rules) do
    expected = keys(plain)
    either = keys(conditional)

    declared =
      MapSet.new(for {field, key} <- @keys, key in Map.fetch!(metadata, field), do: {field, key})

    missing = expected |> MapSet.difference(declared) |> MapSet.difference(either)

    extra =
      declared
      |> MapSet.difference(expected)
      |> MapSet.difference(either)
      |> MapSet.difference(MapSet.new(code_rules))

    exempt =
      if "NoCast" in plain and metadata.id != :sc_dancing,
        do: metadata.allow_skills,
        else: []

    if missing == MapSet.new() and extra == MapSet.new() and exempt == [],
      do: nil,
      else: %{missing: missing, extra: extra, exempt_under_no_cast: exempt}
  end

  defp keys(states) do
    states
    |> Enum.map(&Map.fetch!(@state_keys, &1))
    |> Enum.reject(&(&1 == :unread))
    |> MapSet.new()
  end

  defp rows do
    column = if GameMode.mode() == :renewal, do: 1, else: 2

    @extract
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Map.new(fn line ->
      fields = String.split(line, "\t")
      {String.to_atom(hd(fields)), parse(Enum.at(fields, column))}
    end)
  end

  defp parse("absent"), do: :absent
  defp parse("-"), do: {[], []}

  defp parse(states) do
    {conditional, plain} =
      states |> String.split(",") |> Enum.split_with(&String.ends_with?(&1, "Cond"))

    {plain, Enum.map(conditional, &String.trim_trailing(&1, "Cond"))}
  end
end

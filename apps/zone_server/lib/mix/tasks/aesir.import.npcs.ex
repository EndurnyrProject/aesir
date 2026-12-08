defmodule Mix.Tasks.Aesir.Import.Npcs do
  @shortdoc "Transpiles enabled rAthena NPC content into scoped Elixir modules"
  @moduledoc """
  Transpiles the enabled shared, renewal, and pre-renewal NPC configuration
  graphs into one scoped set of Elixir modules under
  `apps/zone_server/lib/aesir/zone_server/content/npc/`.

      mix aesir.import.npcs [<rathena_root>] [--only <glob>] [--force]

  `<rathena_root>` defaults to `../rathena`. With no `--only`, one run follows
  both `npc/re/scripts_main.conf` and `npc/pre-re/scripts_main.conf`, deduplicates
  shared sources, and generates the complete enabled graph. `--only` remains an
  incremental, non-authoritative selection relative to `npc/` (for example,
  `--only "re/cities/*"`) and may intentionally target disabled sources.
  `--force` regenerates matching entries even when their source is unchanged
  (use after transpiler/codegen changes); hand-edited outputs still divert to
  `_conflicts/`.

  Re-runs are incremental and safe: a manifest
  (`apps/zone_server/priv/npc_transpile/manifest.json`) records the source and
  output hashes per entry; unchanged sources are skipped, changed sources with
  untouched output regenerate in place, and anything hand-edited (or colliding
  with a hand-written module) lands under `content/npc/_conflicts/` for manual
  merging. A full report is written to
  `apps/zone_server/priv/npc_transpile/_transpile_report.md`.
  """
  use Mix.Task

  @requirements ["compile"]

  alias Mix.Tasks.Aesir.Import

  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.Resolver
  alias Aesir.ZoneServer.Npc.Transpiler

  @report_path Path.join(~w(apps zone_server priv npc_transpile _transpile_report.md))

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.config")
    {opts, rest, _} = OptionParser.parse(args, strict: [only: :string, force: :boolean])
    rathena = List.first(rest) || "../rathena"

    unless File.dir?(Path.join(rathena, "npc")) do
      Mix.raise("rAthena root not found at #{rathena} (no npc/ directory)")
    end

    result =
      transpile(rathena,
        only: opts[:only],
        force: Keyword.get(opts, :force, false)
      )

    File.mkdir_p!(Path.dirname(@report_path))
    File.write!(@report_path, report(result))

    Mix.shell().info(
      "npcs: #{length(result.written)} written, #{result.skipped} skipped, " <>
        "#{length(result.conflicts)} conflicts, #{length(result.failures)} failures " <>
        "-> #{@report_path}"
    )
  end

  @doc false
  @spec transpile(Path.t(), keyword()) :: Transpiler.result()
  def transpile(rathena, opts) do
    Resolver.with_source_catalogs(source_catalogs(rathena), fn ->
      Transpiler.run(rathena, opts)
    end)
  end

  defp source_catalogs(rathena) do
    Resolver.source_catalogs(
      source_rows!(rathena, "item_db.yml"),
      source_rows!(rathena, "item_group_db.yml")
    )
  end

  defp source_rows!(rathena, file) do
    path = Path.join([rathena, "db", file])

    Enum.flat_map([:renewal, :pre_renewal], fn mode ->
      Import.read_mode_filtered!(path, mode)
    end)
  end

  defp report(result) do
    """
    # NPC transpile report

    ## Totals

    | metric | count |
    | --- | --- |
    | script/floating entries | #{result.totals.scripts} |
    | global functions | #{result.totals.functions} |
    | duplicate placements | #{result.totals.duplicates} |
    | written | #{length(result.written)} |
    | skipped (unchanged) | #{result.skipped} |
    | conflicts | #{length(result.conflicts)} |
    | failures | #{length(result.failures)} |

    ## Stubbed buildins by call sites

    Implementing one of these (DSL op + `CommandMap` entry) upgrades every
    affected NPC on the next run.

    | buildin | call sites |
    | --- | --- |
    #{stub_rows(result.stubs)}

    ## Conflicts

    #{conflict_rows(result.conflicts)}

    ## Failures

    #{failure_rows(result.failures)}

    ## Unresolved sprite constants (fell back to sprite #{46})

    #{list_or_none(result.unresolved_sprites)}

    ## Orphan duplicates (source NPC not in npc)

    #{list_or_none(result.orphan_duplicates)}

    ## Skipped statement types

    #{skipped_rows(result.skipped_types)}
    """
  end

  defp stub_rows(stubs) when map_size(stubs) == 0, do: "| - | - |"

  defp stub_rows(stubs) do
    stubs
    |> Enum.sort_by(&(-elem(&1, 1)))
    |> Enum.map_join("\n", fn {name, count} -> "| #{name} | #{count} |" end)
  end

  defp conflict_rows([]), do: "None."

  defp conflict_rows(conflicts) do
    Enum.map_join(conflicts, "\n", fn {original, conflict} ->
      "- `#{original}` -> `#{conflict}`"
    end)
  end

  defp failure_rows([]), do: "None."

  defp failure_rows(failures) do
    Enum.map_join(failures, "\n", fn {_kind, file, line, reason} ->
      "- `#{file}:#{line}` — #{inspect(reason) |> String.slice(0, 160)}"
    end)
  end

  defp list_or_none([]), do: "None."
  defp list_or_none(items), do: Enum.map_join(items, "\n", &"- `#{&1}`")

  defp skipped_rows(types) when map_size(types) == 0, do: "None."

  defp skipped_rows(types) do
    Enum.map_join(types, "\n", fn {type, count} -> "- #{type}: #{count}" end)
  end
end
